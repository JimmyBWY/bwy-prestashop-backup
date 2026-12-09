# shellcheck shell=bash
# Assistant de configuration d'un site : bwy-backup init

_ask_schedule() {
  # $1 = libellé, $2 = préfixe des variables (DB ou FILES)
  local label="$1" p="$2" choice v
  echo
  echo "Fréquence de sauvegarde $label :"
  echo "  0) aucune   1) toutes les heures   2) tous les jours   3) chaque semaine   4) chaque mois"
  v="${p}_SCHEDULE"
  case "${!v}" in none) choice=0 ;; hourly) choice=1 ;; daily) choice=2 ;; weekly) choice=3 ;; monthly) choice=4 ;; esac
  choice="$(ask "Choix" "$choice")"
  case "$choice" in
    0) printf -v "$v" none ;;
    1) printf -v "$v" hourly ;;
    2) printf -v "$v" daily ;;
    3) printf -v "$v" weekly ;;
    4) printf -v "$v" monthly ;;
    *) die "Choix invalide : $choice" ;;
  esac
  [ "${!v}" != none ] || return 0

  local tv="${p}_TIME" t
  if [ "${!v}" = hourly ]; then
    t="$(ask "À quelle minute de chaque heure (0-59)" "${!tv#*:}")"
    printf -v "$tv" '00:%02d' "$((10#$t))"
  else
    t="$(ask "Heure de lancement (HH:MM)" "${!tv}")"
    [[ "$t" =~ ^[0-2]?[0-9]:[0-5][0-9]$ ]] || die "Heure invalide : $t"
    printf -v "$tv" '%s' "$t"
  fi
  if [ "${!v}" = weekly ]; then
    local wv="${p}_WEEKDAY"
    t="$(ask "Jour (0 = dimanche, 1 = lundi … 6 = samedi)" "${!wv}")"
    [[ "$t" =~ ^[0-6]$ ]] || die "Jour invalide : $t"
    printf -v "$wv" '%s' "$t"
  fi
  if [ "${!v}" = monthly ]; then
    local mv="${p}_MONTHDAY"
    t="$(ask "Jour du mois (1-28)" "${!mv}")"
    [[ "$t" =~ ^([1-9]|1[0-9]|2[0-8])$ ]] || die "Jour invalide : $t"
    printf -v "$mv" '%s' "$t"
  fi
  local kl="${p}_KEEP_LOCAL" kr="${p}_KEEP_REMOTE"
  t="$(ask "Nombre de sauvegardes $label à garder sur le serveur (0 = toutes)" "${!kl}")"
  is_uint "$t" || die "Nombre invalide : $t"; printf -v "$kl" '%s' "$t"
  t="$(ask "Nombre de sauvegardes $label à garder sur Google Drive (0 = toutes)" "${!kr}")"
  is_uint "$t" || die "Nombre invalide : $t"; printf -v "$kr" '%s' "$t"
}

_q() { printf '%q' "$1"; }

write_config() {
  local file="$1" extra="" p
  for p in "${FILES_EXCLUDES_EXTRA[@]+"${FILES_EXCLUDES_EXTRA[@]}"}"; do extra+=" $(_q "$p")"; done
  umask 077
  cat >"$file" <<EOF
# Configuration bwy-backup du site « $SITE_NAME »
# Générée par « bwy-backup init » le $(_ts). Modifiable à la main (voir docs/guide.md).

SITE_NAME=$(_q "$SITE_NAME")
SITE_ROOT=$(_q "$SITE_ROOT")
PHP_BIN=$(_q "$PHP_BIN")

# --- Base de données ---
# prestashop = identifiants lus dans app/config/parameters.php à chaque sauvegarde
DB_SOURCE=$(_q "$DB_SOURCE")
DB_HOST=$(_q "$DB_HOST")
DB_PORT=$(_q "$DB_PORT")
DB_NAME=$(_q "$DB_NAME")
DB_USER=$(_q "$DB_USER")
DB_PASSWORD_FILE=$(_q "$DB_PASSWORD_FILE")
DB_DUMP_EXTRA_OPTS=$(_q "$DB_DUMP_EXTRA_OPTS")

# Fréquence : none | hourly | daily | weekly | monthly
DB_SCHEDULE=$DB_SCHEDULE
DB_TIME=$DB_TIME
DB_WEEKDAY=$DB_WEEKDAY
DB_MONTHDAY=$DB_MONTHDAY
# Nombre de sauvegardes gardées (0 = toutes)
DB_KEEP_LOCAL=$DB_KEEP_LOCAL
DB_KEEP_REMOTE=$DB_KEEP_REMOTE

# --- Fichiers ---
FILES_SCHEDULE=$FILES_SCHEDULE
FILES_TIME=$FILES_TIME
FILES_WEEKDAY=$FILES_WEEKDAY
FILES_MONTHDAY=$FILES_MONTHDAY
FILES_KEEP_LOCAL=$FILES_KEEP_LOCAL
FILES_KEEP_REMOTE=$FILES_KEEP_REMOTE
# yes = ne pas sauvegarder les miniatures produits (régénérables depuis le BO)
FILES_EXCLUDE_THUMBNAILS=$FILES_EXCLUDE_THUMBNAILS
# Exclusions en plus des caches PrestaShop, relatives à SITE_ROOT (ex. "var/import" "*.zip")
FILES_EXCLUDES_EXTRA=($extra )

# --- Dossier local (hors du dossier web) ---
LOCAL_DIR=$(_q "$LOCAL_DIR")
COMPRESS_LEVEL=$COMPRESS_LEVEL
USE_NICE=$USE_NICE

# --- Google Drive ---
REMOTE_ENABLED=$REMOTE_ENABLED
REMOTE_NAME=$(_q "$REMOTE_NAME")
REMOTE_PATH=$(_q "$REMOTE_PATH")
# yes = les sauvegardes supprimées par la rotation passent par la corbeille Drive (30 jours)
REMOTE_USE_TRASH=$REMOTE_USE_TRASH

# --- Chiffrement ---
ENCRYPT=$ENCRYPT
ENCRYPT_PASSFILE=$(_q "$ENCRYPT_PASSFILE")

# --- Alertes ---
NOTIFY_EMAIL=$(_q "$NOTIFY_EMAIL")
# failure | always | never
NOTIFY_ON=$NOTIFY_ON
NOTIFY_FROM=$(_q "$NOTIFY_FROM")
EOF
  chmod 600 "$file"
}

cmd_init() {
  parse_opts "$@"
  ensure_home
  config_defaults

  echo "Assistant de configuration bwy-backup $BWY_VERSION"
  echo "(Entrée = valeur proposée entre crochets)"
  echo

  SITE_ROOT="$(ask "Dossier de la boutique PrestaShop" "${REST[0]:-$PWD}")"
  SITE_ROOT="$(realpath -m "$SITE_ROOT")"
  [ -d "$SITE_ROOT" ] || die "Dossier introuvable : $SITE_ROOT"

  SITE_NAME="$(ask "Nom court du site (lettres, chiffres, . _ -)" "${OPT_SITE:-$(basename "$SITE_ROOT")}")"
  case "$SITE_NAME" in ''|*[!A-Za-z0-9._-]*) die "Nom invalide : $SITE_NAME" ;; esac
  local conf="$BWY_SITES_DIR/$SITE_NAME.conf"
  if [ -f "$conf" ]; then
    ask_yn "Le site « $SITE_NAME » existe déjà. Reprendre ses valeurs et le modifier ?" o || die "Abandon."
    # shellcheck source=/dev/null
    . "$conf"
  fi
  LOG_FILE="$BWY_LOG_DIR/$SITE_NAME.log"

  # --- Base ---
  PHP_BIN="$(ask "Commande PHP (pour lire la config PrestaShop)" "$PHP_BIN")"
  if [ "$DB_SOURCE" = prestashop ] && db_load_credentials; then
    ok "Base trouvée dans la config PrestaShop : $DB_USER@$DB_HOST/$DB_NAME (préfixe $DB_PREFIX)"
    if db_test_connection; then ok "Connexion à la base OK"; else warn "Connexion à la base impossible pour l'instant."; fi
    rm -f "$DB_CNF"; DB_CNF=""
    DB_HOST="localhost"; DB_PORT=""; DB_NAME=""; DB_USER=""
  else
    warn "Config PrestaShop illisible : saisie manuelle des identifiants."
    DB_SOURCE="manual"
    DB_HOST="$(ask "Hôte MySQL" "$DB_HOST")"
    DB_PORT="$(ask "Port (vide = défaut)" "$DB_PORT")"
    DB_NAME="$(ask "Nom de la base" "$DB_NAME")"
    DB_USER="$(ask "Utilisateur" "$DB_USER")"
    local pw
    read -r -s -p "Mot de passe (non affiché) : " pw; echo
    DB_PASSWORD_FILE="$BWY_SECRETS_DIR/$SITE_NAME.dbpass"
    (umask 077; printf '%s' "$pw" >"$DB_PASSWORD_FILE")
  fi

  _ask_schedule "de la base de données" DB
  _ask_schedule "des fichiers" FILES
  if [ "$FILES_SCHEDULE" != none ]; then
    if ask_yn "Exclure les miniatures produits (img/p/*-*.jpg, régénérables depuis le BO) ?" \
         "$( [ "$FILES_EXCLUDE_THUMBNAILS" = yes ] && echo o || echo n )"; then
      FILES_EXCLUDE_THUMBNAILS=yes
    else
      FILES_EXCLUDE_THUMBNAILS=no
    fi
  fi

  echo
  LOCAL_DIR="$(ask "Dossier local des sauvegardes (hors du dossier web)" "${LOCAL_DIR:-$HOME/backups/$SITE_NAME}")"
  LOCAL_DIR="$(realpath -m "$LOCAL_DIR")"
  case "$LOCAL_DIR/" in "$SITE_ROOT"/*) warn "Ce dossier est dans le site : il risque d'être téléchargeable depuis le web." ;; esac
  mkdir -p "$LOCAL_DIR" && chmod 700 "$LOCAL_DIR"

  # --- Drive ---
  echo
  if ask_yn "Envoyer aussi les sauvegardes sur Google Drive ?" "$( [ "$REMOTE_ENABLED" = yes ] && echo o || echo n )"; then
    REMOTE_ENABLED=yes
    REMOTE_PATH="$(ask "Dossier dans Google Drive" "${REMOTE_PATH:-Backup/$SITE_NAME}")"
    REMOTE_PATH="${REMOTE_PATH#/}"; REMOTE_PATH="${REMOTE_PATH%/}"
    if ! rclone_bin >/dev/null; then
      if ask_yn "rclone n'est pas installé. L'installer maintenant ?" o; then cmd_install_rclone; fi
    fi
    if ! grep -q "^\[$REMOTE_NAME\]$" "$BWY_RCLONE_CONF" 2>/dev/null; then
      if ask_yn "L'accès Google Drive n'est pas encore configuré. Le faire maintenant ?" o; then
        remote_setup "$REMOTE_NAME"
      else
        warn "À faire plus tard : bwy-backup remote setup"
      fi
    fi
  else
    REMOTE_ENABLED=no
  fi

  # --- Chiffrement ---
  echo
  echo "Le chiffrement protège les données clients (RGPD) si le Drive ou le serveur est compromis."
  echo "Sans la phrase de passe, aucune restauration n'est possible : il faut la garder hors du serveur."
  if ask_yn "Chiffrer les sauvegardes ?" "$( [ "$ENCRYPT" = yes ] && echo o || echo n )"; then
    ENCRYPT=yes
    [ -n "$ENCRYPT_PASSFILE" ] || ENCRYPT_PASSFILE="$BWY_SECRETS_DIR/$SITE_NAME.passphrase"
    if [ ! -s "$ENCRYPT_PASSFILE" ]; then
      (umask 077; openssl rand -base64 33 | tr -d '\n' >"$ENCRYPT_PASSFILE")
      echo
      echo "Phrase de passe générée (copiez-la MAINTENANT dans votre gestionnaire de mots de passe) :"
      echo
      echo "    $(cat "$ENCRYPT_PASSFILE")"
      echo
      read -r -p "Entrée une fois la phrase de passe enregistrée… " _ || true
    fi
  else
    ENCRYPT=no
  fi

  # --- Alertes ---
  echo
  NOTIFY_EMAIL="$(ask "Adresse e-mail pour les alertes (vide = aucune)" "$NOTIFY_EMAIL")"
  if [ -n "$NOTIFY_EMAIL" ]; then
    NOTIFY_ON="$(ask "Quand prévenir ? (failure = en cas d'échec, always = à chaque sauvegarde)" "$NOTIFY_ON")"
  fi

  write_config "$conf"
  ok "Configuration enregistrée : $conf"
  echo
  OPT_SITE="$SITE_NAME"; OPT_CONFIG=""
  cmd_show

  echo
  if ask_yn "Vérifier la configuration maintenant (base, dossiers, Drive) ?" o; then
    ( cmd_check ) || warn "Corrigez les points en erreur puis relancez : bwy-backup check --site $SITE_NAME"
  fi
  echo
  if [ "$DB_SCHEDULE" != none ] || [ "$FILES_SCHEDULE" != none ]; then
    if command -v crontab >/dev/null 2>&1 && ask_yn "Installer la planification dans la crontab ?" o; then
      cmd_cron install --site "$SITE_NAME"
    else
      cmd_cron show --site "$SITE_NAME"
    fi
  fi
  echo
  ok "Terminé. Première sauvegarde manuelle conseillée : bwy-backup run all --site $SITE_NAME"
}
