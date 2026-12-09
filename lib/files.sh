# shellcheck shell=bash
# Fichiers : archive tar du dossier de la boutique, avec exclusions.

# Dossiers régénérés automatiquement par PrestaShop (1.6 à 9) : inutile de les sauvegarder.
FILES_DEFAULT_EXCLUDES=(
  "var/cache"
  "var/logs"
  "var/sessions"
  "app/cache"
  "app/logs"
  "img/tmp"
  "cache/smarty/compile/*"
  "cache/smarty/cache/*"
  "cache/cachefs/*"
  "cache/purifier/*"
  "cache/sandbox/*"
  "cache/tcpdf/*"
  "themes/*/cache/*"
  "themes/*/assets/cache/*"
  "error_log"
)

# Liste des motifs d'exclusion relatifs à la racine du site, un par ligne.
files_exclude_patterns() {
  local p
  for p in "${FILES_DEFAULT_EXCLUDES[@]}"; do echo "$p"; done
  # Miniatures produits : 12-home_default.jpg, 12-large_default.webp… (l'original 12.jpg reste).
  [ "$FILES_EXCLUDE_THUMBNAILS" != yes ] || echo "img/p/*-*"
  for p in "${FILES_EXCLUDES_EXTRA[@]+"${FILES_EXCLUDES_EXTRA[@]}"}"; do
    p="${p#./}"; p="${p#/}"; p="${p%/}"
    [ -n "$p" ] && echo "$p"
  done
  # Le dossier de sauvegarde local s'il est dans le site.
  local root local_dir
  root="$(realpath -m "$SITE_ROOT")"
  local_dir="$(realpath -m "$LOCAL_DIR")"
  case "$local_dir/" in "$root"/*) echo "${local_dir#"$root"/}" ;; esac
  return 0
}

# Écrit l'archive tar (non compressée) sur la sortie standard.
# Code retour de tar : 1 = un fichier a changé pendant la lecture (simple avertissement).
files_tar_stream() {
  local args=(--create --file=- --directory="$SITE_ROOT" --anchored
              --warning=no-file-changed --warning=no-file-removed --ignore-failed-read)
  local p
  while IFS= read -r p; do
    args+=("--exclude=./$p")
  done < <(files_exclude_patterns)
  args+=(.)
  debug "tar ${args[*]}"
  local rc=0
  tar "${args[@]}" || rc=$?
  if [ "$rc" -eq 1 ]; then
    warn "Des fichiers ont changé pendant l'archivage (normal sur un site en ligne)."
    return 0
  fi
  return "$rc"
}
