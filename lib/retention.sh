# shellcheck shell=bash
# Rotation : on garde les N sauvegardes les plus récentes de chaque type.
# Les fichiers marqués « -keep » (option --keep) ne sont jamais supprimés.

# Filtre les noms de sauvegardes d'un type (lus sur l'entrée standard), du plus récent au plus ancien.
_filter_backups() {
  local kind="$1"
  grep -E "^${SITE_NAME//./\\.}_${kind}_[0-9]{8}-[0-9]{6}" | grep -v '\.part$' | sort -r || true
}

local_list() {
  local kind="$1"
  [ -d "$LOCAL_DIR/$kind" ] || return 0
  ( cd "$LOCAL_DIR/$kind" && ls -1A ) | _filter_backups "$kind"
}

# Noms à supprimer (au-delà des N plus récents, hors « -keep »).
_to_prune() {
  local keep="$1"
  [ "$keep" -gt 0 ] || return 0
  grep -v -- '-keep\.' | tail -n +"$((keep + 1))" || true
}

prune_kind() {
  local kind="$1" where="$2" keep name count=0
  local upper; upper="$(echo "$kind" | tr '[:lower:]' '[:upper:]')"
  if [ "$where" = local ]; then
    keep="$(eval echo "\$${upper}_KEEP_LOCAL")"
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      if [ "$OPT_DRY_RUN" -eq 1 ]; then
        info "[simulation] supprimerait en local : $kind/$name"
      else
        rm -f -- "$LOCAL_DIR/$kind/$name" && debug "Supprimé en local : $kind/$name"
      fi
      count=$((count + 1))
    done < <(local_list "$kind" | _to_prune "$keep")
  else
    keep="$(eval echo "\$${upper}_KEEP_REMOTE")"
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      if [ "$OPT_DRY_RUN" -eq 1 ]; then
        info "[simulation] supprimerait sur Drive : $kind/$name"
      else
        remote_delete "$kind" "$name" && debug "Supprimé sur Drive : $kind/$name" \
          || warn "Suppression impossible sur Drive : $kind/$name"
      fi
      count=$((count + 1))
    done < <(remote_list "$kind" | _filter_backups "$kind" | _to_prune "$keep")
  fi
  [ "$count" -eq 0 ] || info "Rotation $where/$kind : $count ancienne(s) sauvegarde(s) $( [ "$OPT_DRY_RUN" -eq 1 ] && echo 'à supprimer' || echo supprimée\(s\) ) (on garde $keep)."
}

apply_retention() {
  local kind="$1"
  if [ "$OPT_SCOPE" != remote ]; then prune_kind "$kind" local; fi
  if [ "$OPT_SCOPE" != local ] && [ "$REMOTE_ENABLED" = yes ] && [ "$OPT_LOCAL_ONLY" -eq 0 ]; then
    prune_kind "$kind" remote
  fi
}

cmd_prune() {
  parse_opts "$@"
  load_site
  local kinds=(db files)
  [ "${#REST[@]}" -eq 0 ] || kinds=("${REST[@]}")
  local k
  for k in "${kinds[@]}"; do
    case "$k" in db|files) apply_retention "$k" ;; *) die "Type inconnu : $k (db ou files)" ;; esac
  done
}

cmd_list() {
  parse_opts "$@"
  load_site
  local kinds=(db files) k name size
  [ "${#REST[@]}" -eq 0 ] || kinds=("${REST[@]}")
  for k in "${kinds[@]}"; do
    case "$k" in db|files) ;; *) die "Type inconnu : $k (db ou files)" ;; esac
    if [ "$OPT_SCOPE" != remote ]; then
      echo "== $k, local ($LOCAL_DIR/$k)"
      while IFS= read -r name; do
        [ -n "$name" ] || continue
        printf '  %-60s %10s\n' "$name" "$(human_size "$(file_size "$LOCAL_DIR/$k/$name")")"
      done < <(local_list "$k")
    fi
    if [ "$OPT_SCOPE" != local ] && [ "$REMOTE_ENABLED" = yes ]; then
      echo "== $k, Google Drive ($(remote_dir "$k"))"
      while IFS=';' read -r name size; do
        [ -n "$name" ] || continue
        printf '  %-60s %10s\n' "$name" "$(human_size "${size:-0}")"
      done < <(rc lsf --files-only --format "ps" --separator ";" "$(remote_dir "$k")" 2>/dev/null \
               | _filter_backups "$k")
    fi
  done
}
