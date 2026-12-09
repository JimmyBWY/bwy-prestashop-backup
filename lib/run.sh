# shellcheck shell=bash
# Lancement d'une sauvegarde : base, fichiers, ou les deux.

compress_cmd() {
  if command -v pigz >/dev/null 2>&1; then
    echo "pigz -$COMPRESS_LEVEL -p 2"
  else
    echo "gzip -$COMPRESS_LEVEL"
  fi
}

backup_name() {
  local kind="$1" stamp="$2" ext label=""
  case "$kind" in db) ext="sql.gz" ;; files) ext="tar.gz" ;; esac
  if [ -n "$OPT_LABEL" ]; then
    label="_$(printf '%s' "$OPT_LABEL" | tr -c 'A-Za-z0-9.-' '-' | sed 's/-\{2,\}/-/g; s/^-//; s/-$//')"
  fi
  [ "$OPT_KEEP" -eq 0 ] || label="$label-keep"
  [ "$ENCRYPT" = no ] || ext="$ext.enc"
  echo "${SITE_NAME}_${kind}_${stamp}${label}.${ext}"
}

# Crée l'archive d'un type dans le dossier local. Chemin final dans MADE_FILE.
MADE_FILE=""
make_backup() {
  local kind="$1" stamp="$2" name dir part final
  name="$(backup_name "$kind" "$stamp")"
  dir="$LOCAL_DIR/$kind"
  mkdir -p "$dir"
  chmod 700 "$LOCAL_DIR" "$dir" 2>/dev/null || true
  part="$dir/$name.part"
  final="$dir/$name"
  add_cleanup "rm -f '$part'"

  local comp; comp="$(compress_cmd)"
  local rc=0
  (
    set -o pipefail
    umask 077
    if [ "$kind" = db ]; then
      if [ "$ENCRYPT" = yes ]; then
        db_dump_stream | $comp | encrypt_stream >"$part"
      else
        db_dump_stream | $comp >"$part"
      fi
    else
      if [ "$ENCRYPT" = yes ]; then
        files_tar_stream | $comp | encrypt_stream >"$part"
      else
        files_tar_stream | $comp >"$part"
      fi
    fi
  ) || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -f "$part"
    err "Échec de la création de la sauvegarde $kind (code $rc)"
    return 1
  fi
  [ -s "$part" ] || { rm -f "$part"; err "Sauvegarde $kind vide"; return 1; }

  # Contrôles d'intégrité quand le fichier n'est pas chiffré.
  if [ "$ENCRYPT" = no ]; then
    if [ "$kind" = db ]; then
      if ! gzip -dc "$part" | tail -n 1 | grep -q -- '-- Dump completed'; then
        rm -f "$part"; err "Export de la base incomplet (pas de « Dump completed »)"; return 1
      fi
    else
      gzip -t "$part" || { rm -f "$part"; err "Archive des fichiers corrompue"; return 1; }
    fi
  fi
  mv -f "$part" "$final"
  MADE_FILE="$final"
}

write_state() {
  local kind="$1" status="$2" detail="$3"
  printf '%s|%s|%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$status" "$detail" \
    >"$BWY_STATE_DIR/$SITE_NAME.$kind.last"
}

# Sauvegarde complète d'un type : création, envoi, rotation.
run_kind() {
  local kind="$1" stamp="$2" start final size label
  start=$(date +%s)
  [ "$kind" = db ] && label="base de données" || label="fichiers"
  info "Sauvegarde $label de « $SITE_NAME »…"

  if [ "$kind" = db ]; then
    db_load_credentials || { write_state "$kind" failure "identifiants illisibles"; return 1; }
    db_write_cnf
  else
    [ -d "$SITE_ROOT" ] || { err "Dossier du site absent : $SITE_ROOT"; write_state "$kind" failure "dossier absent"; return 1; }
  fi

  make_backup "$kind" "$stamp" || { write_state "$kind" failure "création"; return 1; }
  final="$MADE_FILE"
  size="$(human_size "$(file_size "$final")")"
  ok "Sauvegarde locale : $final ($size)"

  local remote_status="désactivé"
  if [ "$REMOTE_ENABLED" = yes ] && [ "$OPT_LOCAL_ONLY" -eq 0 ]; then
    info "Envoi sur Google Drive ($(remote_dir "$kind"))…"
    if remote_upload "$final" "$kind"; then
      ok "Envoyé sur Google Drive"
      remote_status="ok"
    else
      err "Échec de l'envoi sur Google Drive (la copie locale est gardée)"
      write_state "$kind" failure "envoi Drive : $(basename "$final")"
      return 1
    fi
  fi

  if [ "$OPT_NO_PRUNE" -eq 0 ]; then
    apply_retention "$kind"
  fi
  local took=$(( $(date +%s) - start ))
  write_state "$kind" success "$(basename "$final") ; $size ; Drive : $remote_status ; ${took}s"
  ok "Sauvegarde $label terminée en ${took}s"
  RUN_SUMMARY+=("$label : $(basename "$final") ($size), Drive : $remote_status, ${took}s")
}

RUN_SUMMARY=()

cmd_run() {
  parse_opts "$@"
  [ "${#REST[@]}" -ge 1 ] || die "Usage : bwy-backup run db|files|all [options]"
  local what="${REST[0]}" kinds
  case "$what" in
    db) kinds=(db) ;;
    files) kinds=(files) ;;
    all|both|tout) kinds=(db files) ;;
    *) die "Type inconnu : $what (db, files ou all)" ;;
  esac
  load_site
  [ "$REMOTE_ENABLED" = no ] || [ "$OPT_LOCAL_ONLY" -eq 1 ] || [ -f "$BWY_RCLONE_CONF" ] \
    || die "Google Drive non configuré (bwy-backup remote setup) : relancez avec --local-only ou configurez-le."
  acquire_lock "$SITE_NAME"

  # Priorité basse pour ne pas ralentir la boutique.
  if [ "$USE_NICE" = yes ]; then
    renice -n 10 -p $$ >/dev/null 2>&1 || true
    command -v ionice >/dev/null 2>&1 && ionice -c 3 -p $$ >/dev/null 2>&1 || true
  fi

  local stamp k failed=()
  stamp="$(date '+%Y%m%d-%H%M%S')"
  _log_file INFO "=== run $what (pid $$) ==="
  for k in "${kinds[@]}"; do
    run_kind "$k" "$stamp" || failed+=("$k")
  done

  if [ "${#failed[@]}" -gt 0 ]; then
    notify failure "ÉCHEC ${failed[*]}" "La sauvegarde ${failed[*]} du site $SITE_NAME a échoué le $(_ts)."
    die "Sauvegarde en échec : ${failed[*]} (journal : $LOG_FILE)"
  fi
  notify success "OK $what" "$(printf '%s\n' "${RUN_SUMMARY[@]}")"
}

cmd_status() {
  parse_opts "$@"
  load_site
  local k f when status detail label
  for k in db files; do
    [ "$k" = db ] && label="Base de données" || label="Fichiers"
    f="$BWY_STATE_DIR/$SITE_NAME.$k.last"
    if [ -f "$f" ]; then
      IFS='|' read -r when status detail <"$f"
      [ "$status" = success ] && status="OK" || status="ÉCHEC"
      printf '%-16s %-6s le %s  %s\n' "$label" "$status" "$when" "$detail"
    else
      printf '%-16s jamais lancée\n' "$label"
    fi
  done
}
