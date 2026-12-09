# shellcheck shell=bash
# Google Drive via rclone (compte de service Google Workspace).

rclone_bin() {
  if [ -x "$BWY_HOME/bin/rclone" ]; then
    echo "$BWY_HOME/bin/rclone"
  elif command -v rclone >/dev/null 2>&1; then
    command -v rclone
  else
    return 1
  fi
}

rc() {
  local bin
  bin="$(rclone_bin)" || die "rclone introuvable : lancez « bwy-backup install-rclone »"
  local flags=(--config "$BWY_RCLONE_CONF" --retries 5 --low-level-retries 20)
  [ "$VERBOSE" -eq 1 ] && flags+=(-v) || flags+=(-q)
  [ "$REMOTE_USE_TRASH" = yes ] && flags+=(--drive-use-trash=true) || flags+=(--drive-use-trash=false)
  "$bin" "${flags[@]}" "$@"
}

remote_dir() { echo "$REMOTE_NAME:$REMOTE_PATH/$1"; }

remote_test() {
  [ -f "$BWY_RCLONE_CONF" ] || { err "Google Drive non configuré : bwy-backup remote setup"; return 1; }
  local probe=".bwy-backup-test-$$"
  rc mkdir "$REMOTE_NAME:$REMOTE_PATH" || return 1
  printf 'test %s\n' "$(_ts)" | rc rcat "$REMOTE_NAME:$REMOTE_PATH/$probe" || return 1
  rc deletefile --drive-use-trash=false "$REMOTE_NAME:$REMOTE_PATH/$probe" || return 1
  return 0
}

# Envoie un fichier local dans le sous-dossier db/ ou files/ du Drive.
remote_upload() {
  local file="$1" kind="$2"
  rc copyto "$file" "$(remote_dir "$kind")/$(basename "$file")" \
     --checksum --drive-chunk-size 64M --transfers 1
}

# Liste les noms de fichiers d'un sous-dossier Drive.
remote_list() {
  local kind="$1"
  rc lsf --files-only "$(remote_dir "$kind")" 2>/dev/null || true
}

remote_size() {
  local kind="$1" name="$2"
  rc lsf --files-only --format s "$(remote_dir "$kind")/$name" 2>/dev/null | head -n1
}

remote_delete() {
  local kind="$1" name="$2"
  rc deletefile "$(remote_dir "$kind")/$name"
}

cmd_remote() {
  local sub="${1:-}"
  [ $# -gt 0 ] && shift
  case "$sub" in
    setup) remote_setup "$@" ;;
    test)
      parse_opts "$@"; load_site
      if remote_test; then ok "Écriture dans $REMOTE_NAME:$REMOTE_PATH OK"; else die "Test Google Drive échoué (relancez avec -v pour le détail)"; fi ;;
    *) die "Usage : bwy-backup remote setup|test" ;;
  esac
}

# Écrit (ou remplace) la section [nom] du rclone.conf de l'outil.
_write_rclone_section() {
  local name="$1"; shift
  local tmp
  tmp="$(mktemp "$BWY_HOME/.rclone.XXXXXX")"
  if [ -f "$BWY_RCLONE_CONF" ]; then
    awk -v s="[$name]" '
      /^\[.*\]$/ { skip = ($0 == s) }
      !skip { print }
    ' "$BWY_RCLONE_CONF" >"$tmp"
  fi
  {
    echo "[$name]"
    local kv
    for kv in "$@"; do echo "$kv"; done
    echo
  } >>"$tmp"
  mv "$tmp" "$BWY_RCLONE_CONF"
  chmod 600 "$BWY_RCLONE_CONF"
}

remote_setup() {
  parse_opts "$@"
  ensure_home
  local name="${REST[0]:-gdrive}"
  cat <<EOF
Configuration de Google Drive (accès « $name »)

Il faut un compte de service Google Cloud et sa clé JSON.
Pas à pas : docs/google-workspace.md

Deux façons d'écrire dans Drive :
  1) Dans « Mon Drive » d'un utilisateur Workspace (ex. dossier /Backup)
     → délégation au niveau du domaine, le compte de service agit au nom de l'utilisateur.
  2) Dans un Drive partagé
     → le compte de service est ajouté comme « Gestionnaire de contenu » du Drive partagé.
EOF
  local key mode email drive_id dest
  key="$(ask "Chemin du fichier JSON de la clé du compte de service")"
  [ -f "$key" ] || die "Fichier introuvable : $key"
  grep -q '"type": *"service_account"' "$key" || die "Ce fichier n'est pas une clé de compte de service."
  dest="$BWY_SECRETS_DIR/$name-service-account.json"
  if [ "$(realpath "$key")" != "$(realpath -m "$dest")" ]; then
    cp "$key" "$dest"
  fi
  chmod 600 "$dest"
  ok "Clé copiée dans $dest"
  [ "$(realpath "$key")" = "$(realpath "$dest")" ] || warn "Pensez à supprimer la copie d'origine : $key"

  mode="$(ask "Mode (1 = Mon Drive d'un utilisateur, 2 = Drive partagé)" 1)"
  case "$mode" in
    1)
      email="$(ask "Adresse de l'utilisateur Workspace dont on utilise le Drive")"
      [ -n "$email" ] || die "Adresse vide."
      _write_rclone_section "$name" "type = drive" "scope = drive" \
        "service_account_file = $dest" "impersonate = $email"
      ;;
    2)
      drive_id="$(ask "ID du Drive partagé (la fin de son URL drive.google.com/drive/folders/…)")"
      [ -n "$drive_id" ] || die "ID vide."
      _write_rclone_section "$name" "type = drive" "scope = drive" \
        "service_account_file = $dest" "team_drive = $drive_id"
      ;;
    *) die "Mode inconnu : $mode" ;;
  esac
  ok "Accès « $name » enregistré dans $BWY_RCLONE_CONF"

  if rclone_bin >/dev/null; then
    local bin; bin="$(rclone_bin)"
    if "$bin" --config "$BWY_RCLONE_CONF" -q lsd "$name:" >/dev/null; then
      ok "Connexion à Google Drive OK"
    else
      warn "Connexion à Google Drive refusée : vérifiez la délégation ou le partage (docs/google-workspace.md)."
    fi
  else
    warn "rclone n'est pas installé : bwy-backup install-rclone"
  fi
}

cmd_install_rclone() {
  parse_opts "$@"
  ensure_home
  local arch url tmp
  case "$(uname -m)" in
    x86_64|amd64) arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    i?86) arch=386 ;;
    *) die "Architecture non gérée : $(uname -m)" ;;
  esac
  url="https://downloads.rclone.org/rclone-current-linux-$arch.zip"
  tmp="$(mktemp -d)"
  add_cleanup "rm -rf '$tmp'"
  info "Téléchargement de $url"
  curl -fsSL -o "$tmp/rclone.zip" "$url" || die "Téléchargement impossible."
  command -v unzip >/dev/null 2>&1 || die "unzip introuvable."
  unzip -q "$tmp/rclone.zip" -d "$tmp"
  mkdir -p "$BWY_HOME/bin"
  install -m 755 "$tmp"/rclone-*-linux-"$arch"/rclone "$BWY_HOME/bin/rclone"
  ok "rclone installé : $BWY_HOME/bin/rclone ($("$BWY_HOME/bin/rclone" version | head -n1))"
}

cmd_fetch() {
  parse_opts "$@"
  load_site
  [ "${#REST[@]}" -ge 1 ] || die "Usage : bwy-backup fetch <nom du fichier>"
  local name kind
  name="$(basename "${REST[0]}")"
  case "$name" in
    *_db_*) kind=db ;;
    *_files_*) kind=files ;;
    *) die "Nom de sauvegarde non reconnu : $name" ;;
  esac
  mkdir -p "$LOCAL_DIR/$kind"
  [ ! -e "$LOCAL_DIR/$kind/$name" ] || die "Déjà présent en local : $LOCAL_DIR/$kind/$name"
  info "Téléchargement de $(remote_dir "$kind")/$name"
  rc copyto "$(remote_dir "$kind")/$name" "$LOCAL_DIR/$kind/$name" || die "Téléchargement impossible."
  ok "Téléchargé : $LOCAL_DIR/$kind/$name"
}
