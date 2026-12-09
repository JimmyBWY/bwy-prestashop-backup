# shellcheck shell=bash
# Planification : lignes cron générées à partir de la configuration du site.

_cron_spec() {
  local sched="$1" time="$2" wd="$3" md="$4" h m
  h="${time%%:*}"; m="${time##*:}"
  h=$((10#${h:-0})); m=$((10#${m:-0}))
  case "$sched" in
    hourly)  echo "$m * * * *" ;;
    daily)   echo "$m $h * * *" ;;
    weekly)  echo "$m $h * * $wd" ;;
    monthly) echo "$m $h $md * *" ;;
    *) return 1 ;;
  esac
}

cron_lines() {
  local bin site_opt
  bin="$(realpath "$BWY_ROOT/bin/bwy-backup")"
  if [ -n "$OPT_CONFIG" ]; then
    site_opt="--config $(realpath "$OPT_CONFIG")"
  else
    site_opt="--site $SITE_NAME"
  fi
  local env="PATH=/usr/local/bin:/usr/bin:/bin BWY_BACKUP_HOME=$BWY_HOME"
  local spec
  if spec="$(_cron_spec "$DB_SCHEDULE" "$DB_TIME" "$DB_WEEKDAY" "$DB_MONTHDAY")"; then
    echo "$spec $env $bin run db $site_opt --quiet"
  fi
  if spec="$(_cron_spec "$FILES_SCHEDULE" "$FILES_TIME" "$FILES_WEEKDAY" "$FILES_MONTHDAY")"; then
    echo "$spec $env $bin run files $site_opt --quiet"
  fi
  return 0
}

_cron_begin() { echo "# BEGIN bwy-backup:$SITE_NAME"; }
_cron_end()   { echo "# END bwy-backup:$SITE_NAME"; }

_current_crontab_without_site() {
  local begin end
  begin="$(_cron_begin)"; end="$(_cron_end)"
  crontab -l 2>/dev/null | awk -v b="$begin" -v e="$end" '
    $0 == b { skip = 1; next }
    $0 == e { skip = 0; next }
    !skip { print }
  '
}

cmd_cron() {
  local sub="${1:-show}"
  [ $# -gt 0 ] && shift
  parse_opts "$@"
  load_site
  case "$sub" in
    show)
      local lines; lines="$(cron_lines)"
      if [ -z "$lines" ]; then
        info "Aucune sauvegarde automatique prévue pour « $SITE_NAME »."
        return 0
      fi
      echo "Lignes cron pour « $SITE_NAME » (cPanel > Tâches cron : copiez la planification puis la commande) :"
      echo
      printf '%s\n' "$lines"
      echo
      echo "Les erreurs sont écrites sur la sortie d'erreur : cPanel les envoie à l'adresse e-mail des tâches cron."
      ;;
    install)
      command -v crontab >/dev/null 2>&1 || die "La commande crontab est introuvable : utilisez « bwy-backup cron show » et cPanel."
      local new
      new="$( _current_crontab_without_site
              lines="$(cron_lines)"
              if [ -n "$lines" ]; then _cron_begin; printf '%s\n' "$lines"; _cron_end; fi )"
      printf '%s\n' "$new" | crontab - || die "Écriture de la crontab impossible."
      ok "Crontab mise à jour pour « $SITE_NAME » :"
      crontab -l | awk -v b="$(_cron_begin)" -v e="$(_cron_end)" '$0==b{p=1} p{print} $0==e{p=0}'
      ;;
    remove)
      command -v crontab >/dev/null 2>&1 || die "La commande crontab est introuvable."
      _current_crontab_without_site | crontab - || die "Écriture de la crontab impossible."
      ok "Tâches cron de « $SITE_NAME » retirées."
      ;;
    *) die "Usage : bwy-backup cron show|install|remove" ;;
  esac
}
