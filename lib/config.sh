# shellcheck shell=bash
# Chargement et vérification de la configuration d'un site.

CONF_FILE=""

config_defaults() {
  SITE_NAME=""
  SITE_ROOT=""
  PHP_BIN="php"

  DB_SOURCE="prestashop"     # prestashop : lit app/config/parameters.php | manual
  DB_HOST="localhost"
  DB_PORT=""
  DB_NAME=""
  DB_USER=""
  DB_PASSWORD_FILE=""
  DB_DUMP_EXTRA_OPTS=""

  DB_SCHEDULE="daily"        # none | hourly | daily | weekly | monthly
  DB_TIME="03:15"            # HH:MM (hourly : seules les minutes comptent)
  DB_WEEKDAY="0"             # 0 = dimanche … 6 = samedi (weekly)
  DB_MONTHDAY="1"            # 1 … 28 (monthly)
  DB_KEEP_LOCAL="7"
  DB_KEEP_REMOTE="30"

  FILES_SCHEDULE="weekly"
  FILES_TIME="04:15"
  FILES_WEEKDAY="0"
  FILES_MONTHDAY="1"
  FILES_KEEP_LOCAL="2"
  FILES_KEEP_REMOTE="8"
  FILES_EXCLUDE_THUMBNAILS="no"
  FILES_EXCLUDES_EXTRA=()

  LOCAL_DIR=""
  COMPRESS_LEVEL="6"
  USE_NICE="yes"

  REMOTE_ENABLED="yes"
  REMOTE_NAME="gdrive"
  REMOTE_PATH=""
  REMOTE_USE_TRASH="yes"

  ENCRYPT="no"
  ENCRYPT_PASSFILE=""

  NOTIFY_EMAIL=""
  NOTIFY_ON="failure"        # failure | always | never
  NOTIFY_FROM=""
}

list_site_names() {
  [ -d "$BWY_SITES_DIR" ] || return 0
  local f
  for f in "$BWY_SITES_DIR"/*.conf; do
    [ -e "$f" ] || continue
    basename "$f" .conf
  done
}

# Charge le site indiqué par --config / --site, ou le seul site configuré.
load_site() {
  ensure_home
  config_defaults
  if [ -n "$OPT_CONFIG" ]; then
    CONF_FILE="$OPT_CONFIG"
  elif [ -n "$OPT_SITE" ]; then
    CONF_FILE="$BWY_SITES_DIR/$OPT_SITE.conf"
  else
    local names=() n
    while IFS= read -r n; do names+=("$n"); done < <(list_site_names)
    case "${#names[@]}" in
      0) die "Aucun site configuré. Lancez d'abord : bwy-backup init" ;;
      1) CONF_FILE="$BWY_SITES_DIR/${names[0]}.conf" ;;
      *) die "Plusieurs sites configurés (${names[*]}) : précisez --site NOM" ;;
    esac
  fi
  [ -f "$CONF_FILE" ] || die "Configuration introuvable : $CONF_FILE"
  # shellcheck source=/dev/null
  . "$CONF_FILE"
  [ -n "$SITE_NAME" ] || SITE_NAME="$(basename "$CONF_FILE" .conf)"
  [ -n "$LOCAL_DIR" ] || LOCAL_DIR="$HOME/backups/$SITE_NAME"
  [ -n "$REMOTE_PATH" ] || REMOTE_PATH="Backup/$SITE_NAME"
  LOG_FILE="$BWY_LOG_DIR/$SITE_NAME.log"
  validate_config
}

validate_config() {
  case "$SITE_NAME" in *[!A-Za-z0-9._-]*) die "SITE_NAME ne doit contenir que lettres, chiffres, . _ -" ;; esac
  [ -n "$SITE_ROOT" ] || die "SITE_ROOT est vide dans $CONF_FILE"
  local t v
  for t in DB FILES; do
    v="${t}_SCHEDULE"
    case "${!v}" in none|hourly|daily|weekly|monthly) ;; *) die "$v invalide : ${!v}" ;; esac
    for v in "${t}_KEEP_LOCAL" "${t}_KEEP_REMOTE"; do
      is_uint "${!v}" || die "$v doit être un nombre (0 = tout garder)"
    done
  done
  case "$ENCRYPT" in yes|no) ;; *) die "ENCRYPT doit valoir yes ou no" ;; esac
  case "$REMOTE_ENABLED" in yes|no) ;; *) die "REMOTE_ENABLED doit valoir yes ou no" ;; esac
  if [ "$ENCRYPT" = yes ]; then
    [ -r "$ENCRYPT_PASSFILE" ] || die "ENCRYPT=yes mais la phrase de passe est illisible : $ENCRYPT_PASSFILE"
  fi
  # Le dossier local ne doit pas être accessible depuis le web.
  case "$(realpath -m "$LOCAL_DIR")/" in
    "$(realpath -m "$SITE_ROOT")"/*) warn "LOCAL_DIR est dans le dossier du site : il sera exclu de l'archive, mais il est peut-être accessible depuis le web." ;;
  esac
  return 0
}

cmd_sites() {
  parse_opts "$@"
  ensure_home
  local n found=0
  while IFS= read -r n; do
    found=1
    printf '%s\t%s\n' "$n" "$BWY_SITES_DIR/$n.conf"
  done < <(list_site_names)
  [ "$found" -eq 1 ] || info "Aucun site configuré (bwy-backup init)."
}

schedule_label() {
  local sched="$1" time="$2" wd="$3" md="$4"
  local days=(dimanche lundi mardi mercredi jeudi vendredi samedi)
  case "$sched" in
    none)    echo "pas de sauvegarde automatique" ;;
    hourly)  echo "toutes les heures à la minute ${time#*:}" ;;
    daily)   echo "tous les jours à $time" ;;
    weekly)  echo "chaque ${days[$((wd % 7))]} à $time" ;;
    monthly) echo "le $md de chaque mois à $time" ;;
  esac
}

cmd_show() {
  parse_opts "$@"
  load_site
  cat <<EOF
Site            : $SITE_NAME  ($CONF_FILE)
Dossier du site : $SITE_ROOT
Base            : $( [ "$DB_SOURCE" = prestashop ] && echo "lue dans la config PrestaShop" || echo "$DB_USER@$DB_HOST/$DB_NAME" )
Base de données : $(schedule_label "$DB_SCHEDULE" "$DB_TIME" "$DB_WEEKDAY" "$DB_MONTHDAY") ; garder $DB_KEEP_LOCAL en local, $DB_KEEP_REMOTE sur Drive
Fichiers        : $(schedule_label "$FILES_SCHEDULE" "$FILES_TIME" "$FILES_WEEKDAY" "$FILES_MONTHDAY") ; garder $FILES_KEEP_LOCAL en local, $FILES_KEEP_REMOTE sur Drive
Miniatures      : $( [ "$FILES_EXCLUDE_THUMBNAILS" = yes ] && echo exclues || echo incluses )
Dossier local   : $LOCAL_DIR
Google Drive    : $( [ "$REMOTE_ENABLED" = yes ] && echo "$REMOTE_NAME:$REMOTE_PATH" || echo désactivé )
Chiffrement     : $ENCRYPT
Alerte e-mail   : ${NOTIFY_EMAIL:-aucune} ($NOTIFY_ON)
Journal         : $LOG_FILE
EOF
}

cmd_check() {
  parse_opts "$@"
  load_site
  local fail=0
  info "Vérification du site « $SITE_NAME »"

  if [ -d "$SITE_ROOT" ]; then ok "Dossier du site : $SITE_ROOT"; else err "Dossier du site absent : $SITE_ROOT"; fail=1; fi

  local t
  for t in mysqldump mysql gzip tar; do
    if command -v "$t" >/dev/null 2>&1; then ok "Commande $t trouvée"; else err "Commande $t introuvable"; fail=1; fi
  done
  [ "$ENCRYPT" = no ] || { command -v openssl >/dev/null 2>&1 && ok "openssl trouvé" || { err "openssl introuvable"; fail=1; }; }

  if db_load_credentials; then
    ok "Identifiants de la base lus ($DB_USER@$DB_HOST/$DB_NAME)"
    if db_test_connection; then ok "Connexion à la base OK"; else err "Connexion à la base impossible"; fail=1; fi
  else
    err "Impossible de lire les identifiants de la base"; fail=1
  fi

  if mkdir -p "$LOCAL_DIR/db" "$LOCAL_DIR/files" 2>/dev/null && [ -w "$LOCAL_DIR" ]; then
    ok "Dossier local inscriptible : $LOCAL_DIR ($(df -h "$LOCAL_DIR" | awk 'NR==2 {print $4}') libres)"
  else
    err "Dossier local non inscriptible : $LOCAL_DIR"; fail=1
  fi

  if [ "$REMOTE_ENABLED" = yes ]; then
    if remote_test; then ok "Google Drive accessible : $REMOTE_NAME:$REMOTE_PATH"; else err "Google Drive inaccessible"; fail=1; fi
  else
    info "Google Drive désactivé pour ce site."
  fi

  [ "$fail" -eq 0 ] && ok "Tout est prêt." || die "Des vérifications ont échoué."
}
