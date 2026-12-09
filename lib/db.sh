# shellcheck shell=bash
# Base de données : lecture des identifiants et export (mysqldump).

DB_PASSWORD=""
DB_SOCKET=""
DB_PREFIX=""
DB_CNF=""

_ps_config_file() {
  if [ -f "$SITE_ROOT/app/config/parameters.php" ]; then
    echo "$SITE_ROOT/app/config/parameters.php"        # PrestaShop 1.7, 8, 9
  elif [ -f "$SITE_ROOT/config/settings.inc.php" ]; then
    echo "$SITE_ROOT/config/settings.inc.php"          # PrestaShop 1.6
  else
    return 1
  fi
}

# Lit la config PrestaShop avec PHP. Sort 6 lignes en base64 :
# hôte, port, base, utilisateur, mot de passe, préfixe.
_ps_read_with_php() {
  local file="$1"
  "$PHP_BIN" -d display_errors=stderr -r '
    $f = $argv[1];
    if (substr($f, -14) === "parameters.php") {
        $c = include $f;
        $p = $c["parameters"];
        $o = [$p["database_host"], isset($p["database_port"]) ? $p["database_port"] : "",
              $p["database_name"], $p["database_user"], $p["database_password"],
              isset($p["database_prefix"]) ? $p["database_prefix"] : ""];
    } else {
        include $f;
        $o = [_DB_SERVER_, "", _DB_NAME_, _DB_USER_, _DB_PASSWD_, _DB_PREFIX_];
    }
    foreach ($o as $v) { echo base64_encode((string) $v), "\n"; }
  ' "$file"
}

# Sans PHP : lecture simple de parameters.php (valeurs entre apostrophes).
_ps_read_with_sed() {
  local file="$1" k v
  case "$file" in *parameters.php) ;; *) return 1 ;; esac
  for k in database_host database_port database_name database_user database_password database_prefix; do
    v="$(sed -n "s/^[[:space:]]*'$k'[[:space:]]*=>[[:space:]]*'\(.*\)',[[:space:]]*\$/\1/p" "$file" | head -n1)"
    v="${v//\\\'/\'}"; v="${v//\\\\/\\}"
    printf '%s' "$v" | base64 -w0; echo
  done
}

db_load_credentials() {
  if [ "$DB_SOURCE" = prestashop ]; then
    local file out
    file="$(_ps_config_file)" || { err "Config PrestaShop introuvable dans $SITE_ROOT"; return 1; }
    if command -v "$PHP_BIN" >/dev/null 2>&1 && out="$(_ps_read_with_php "$file" 2>/dev/null)" && [ -n "$out" ]; then
      debug "Identifiants lus avec $PHP_BIN dans $file"
    elif out="$(_ps_read_with_sed "$file")" && [ -n "$out" ]; then
      debug "Identifiants lus sans PHP dans $file"
    else
      err "Lecture impossible de $file (vérifiez PHP_BIN)"; return 1
    fi
    local lines=()
    mapfile -t lines <<<"$out"
    DB_HOST="$(printf '%s' "${lines[0]}" | base64 -d)"
    DB_PORT="$(printf '%s' "${lines[1]}" | base64 -d)"
    DB_NAME="$(printf '%s' "${lines[2]}" | base64 -d)"
    DB_USER="$(printf '%s' "${lines[3]}" | base64 -d)"
    DB_PASSWORD="$(printf '%s' "${lines[4]}" | base64 -d)"
    DB_PREFIX="$(printf '%s' "${lines[5]}" | base64 -d)"
  else
    [ -z "$DB_PASSWORD_FILE" ] || [ -r "$DB_PASSWORD_FILE" ] || { err "Mot de passe illisible : $DB_PASSWORD_FILE"; return 1; }
    [ -z "$DB_PASSWORD_FILE" ] || DB_PASSWORD="$(cat "$DB_PASSWORD_FILE")"
  fi
  # hôte:port ou hôte:/chemin/socket
  case "$DB_HOST" in
    *:/*) DB_SOCKET="${DB_HOST#*:}"; DB_HOST="${DB_HOST%%:*}" ;;
    *:*)  [ -n "$DB_PORT" ] || DB_PORT="${DB_HOST##*:}"; DB_HOST="${DB_HOST%:*}" ;;
  esac
  [ -n "$DB_NAME" ] && [ -n "$DB_USER" ] || { err "Nom de base ou utilisateur vide"; return 1; }
  return 0
}

_cnf_escape() { local v="${1//\\/\\\\}"; printf '"%s"' "${v//\"/\\\"}"; }

# Fichier d'options MySQL temporaire (le mot de passe n'apparaît pas dans « ps »).
db_write_cnf() {
  [ -n "$DB_CNF" ] && [ -f "$DB_CNF" ] && return 0
  DB_CNF="$(umask 077; mktemp "$BWY_STATE_DIR/.my.XXXXXX")"
  {
    echo "[client]"
    echo "user=$(_cnf_escape "$DB_USER")"
    echo "password=$(_cnf_escape "$DB_PASSWORD")"
    echo "host=$(_cnf_escape "$DB_HOST")"
    [ -z "$DB_PORT" ] || echo "port=$DB_PORT"
    [ -z "$DB_SOCKET" ] || echo "socket=$(_cnf_escape "$DB_SOCKET")"
  } >"$DB_CNF"
  add_cleanup "rm -f '$DB_CNF'"
}

db_test_connection() {
  db_write_cnf
  mysql --defaults-extra-file="$DB_CNF" -N -e 'SELECT 1' "$DB_NAME" >/dev/null 2>&1
}

# Exporte la base sur la sortie standard (SQL brut).
db_dump_stream() {
  db_write_cnf
  local opts=(--single-transaction --quick --routines --triggers --no-tablespaces
              --default-character-set=utf8mb4 --add-drop-table --hex-blob)
  # Certaines versions de mysqldump (MySQL 8) ajoutent des stats incompatibles avec MariaDB.
  if mysqldump --help 2>/dev/null | grep -q -- '--column-statistics'; then
    opts+=(--column-statistics=0)
  fi
  # shellcheck disable=SC2206
  [ -z "$DB_DUMP_EXTRA_OPTS" ] || opts+=($DB_DUMP_EXTRA_OPTS)
  mysqldump --defaults-extra-file="$DB_CNF" "${opts[@]}" "$DB_NAME"
}
