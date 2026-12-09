# shellcheck shell=bash
# Fonctions communes : journalisation, options, verrou, utilitaires.

BWY_HOME="${BWY_BACKUP_HOME:-$HOME/.bwy-backup}"
BWY_SITES_DIR="$BWY_HOME/sites"
BWY_STATE_DIR="$BWY_HOME/state"
BWY_LOG_DIR="$BWY_HOME/logs"
BWY_SECRETS_DIR="$BWY_HOME/secrets"
BWY_RCLONE_CONF="$BWY_HOME/rclone.conf"

QUIET=0
VERBOSE=0
OPT_SITE=""
OPT_CONFIG=""
OPT_LOCAL_ONLY=0
OPT_NO_PRUNE=0
OPT_KEEP=0
OPT_LABEL=""
OPT_DRY_RUN=0
OPT_SCOPE="both"   # both | local | remote
OPT_YES=0
REST=()

# Fichier journal du site en cours (défini par load_site).
LOG_FILE=""

_ts() { date '+%Y-%m-%d %H:%M:%S'; }

_log_file() {
  [ -n "$LOG_FILE" ] || return 0
  printf '%s [%s] %s\n' "$(_ts)" "$1" "$2" >>"$LOG_FILE" 2>/dev/null || true
}

info() {
  _log_file INFO "$*"
  [ "$QUIET" -eq 1 ] || printf '%s\n' "$*"
}

ok() {
  _log_file OK "$*"
  [ "$QUIET" -eq 1 ] || printf '\033[32m✔\033[0m %s\n' "$*"
}

warn() {
  _log_file WARN "$*"
  printf '\033[33m⚠ %s\033[0m\n' "$*" >&2
}

err() {
  _log_file ERROR "$*"
  printf '\033[31m✘ %s\033[0m\n' "$*" >&2
}

debug() {
  [ "$VERBOSE" -eq 1 ] || return 0
  _log_file DEBUG "$*"
  printf '  · %s\n' "$*" >&2
}

die() {
  err "$*"
  exit 1
}

ensure_home() {
  umask 077
  mkdir -p "$BWY_HOME" "$BWY_SITES_DIR" "$BWY_STATE_DIR" "$BWY_LOG_DIR" "$BWY_SECRETS_DIR"
  chmod 700 "$BWY_HOME" "$BWY_SECRETS_DIR" 2>/dev/null || true
}

# Analyse les options communes. Les arguments restants vont dans REST.
parse_opts() {
  REST=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --site)       [ $# -ge 2 ] || die "--site attend un nom"; OPT_SITE="$2"; shift 2 ;;
      --site=*)     OPT_SITE="${1#*=}"; shift ;;
      --config)     [ $# -ge 2 ] || die "--config attend un fichier"; OPT_CONFIG="$2"; shift 2 ;;
      --config=*)   OPT_CONFIG="${1#*=}"; shift ;;
      -q|--quiet)   QUIET=1; shift ;;
      -v|--verbose) VERBOSE=1; shift ;;
      --local-only) OPT_LOCAL_ONLY=1; shift ;;
      --no-prune)   OPT_NO_PRUNE=1; shift ;;
      --keep)       OPT_KEEP=1; shift ;;
      --label)      [ $# -ge 2 ] || die "--label attend un texte"; OPT_LABEL="$2"; shift 2 ;;
      --label=*)    OPT_LABEL="${1#*=}"; shift ;;
      --dry-run)    OPT_DRY_RUN=1; shift ;;
      --local)      OPT_SCOPE="local"; shift ;;
      --remote)     OPT_SCOPE="remote"; shift ;;
      -y|--yes)     OPT_YES=1; shift ;;
      -h|--help)    usage; exit 0 ;;
      --)           shift; REST+=("$@"); break ;;
      -*)           die "Option inconnue : $1" ;;
      *)            REST+=("$1"); shift ;;
    esac
  done
}

# Actions de nettoyage exécutées à la sortie (fichiers temporaires, verrou).
CLEANUPS=()
add_cleanup() { CLEANUPS+=("$1"); }
run_cleanups() {
  local c
  for c in "${CLEANUPS[@]+"${CLEANUPS[@]}"}"; do eval "$c" || true; done
}
trap run_cleanups EXIT

# Taille lisible d'un fichier.
human_size() {
  local bytes="$1"
  awk -v b="$bytes" 'BEGIN {
    split("o Ko Mo Go To", u, " "); i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i]
  }'
}

file_size() { stat -c %s "$1" 2>/dev/null || wc -c <"$1"; }

# Verrou par site : une seule sauvegarde à la fois (les autres attendent).
LOCK_FD=""
acquire_lock() {
  local name="$1" wait_s="${2:-7200}"
  local lock="$BWY_STATE_DIR/$name.lock"
  if command -v flock >/dev/null 2>&1; then
    exec {LOCK_FD}>"$lock"
    if ! flock -n "$LOCK_FD"; then
      info "Une autre sauvegarde de « $name » est en cours, attente (max ${wait_s}s)…"
      flock -w "$wait_s" "$LOCK_FD" || die "Verrou toujours pris après ${wait_s}s, abandon."
    fi
  else
    local waited=0
    until mkdir "$lock.d" 2>/dev/null; do
      [ "$waited" -ge "$wait_s" ] && die "Verrou $lock.d toujours pris, abandon."
      sleep 10; waited=$((waited + 10))
    done
    add_cleanup "rmdir '$lock.d' 2>/dev/null"
  fi
}

# Demande une valeur avec une valeur par défaut.
ask() {
  local prompt="$1" default="${2:-}" answer
  if [ -n "$default" ]; then
    read -r -p "$prompt [$default] : " answer || true
  else
    read -r -p "$prompt : " answer || true
  fi
  printf '%s' "${answer:-$default}"
}

# Oui / non. Renvoie 0 pour oui.
ask_yn() {
  local prompt="$1" default="${2:-o}" answer
  read -r -p "$prompt [$( [ "$default" = o ] && echo O/n || echo o/N )] : " answer || true
  answer="${answer:-$default}"
  case "$answer" in o|O|oui|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
