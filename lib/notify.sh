# shellcheck shell=bash
# Alerte e-mail (sendmail ou mail, présents sur les hébergements cPanel).

notify() {
  local status="$1" subject="$2" body="$3"
  [ -n "$NOTIFY_EMAIL" ] || return 0
  case "$NOTIFY_ON" in
    never) return 0 ;;
    failure) [ "$status" = failure ] || return 0 ;;
  esac
  local from="${NOTIFY_FROM:-$(id -un)@$(hostname -f 2>/dev/null || hostname)}"
  local full_subject="[bwy-backup] $SITE_NAME : $subject"
  local sendmail=""
  for sendmail in /usr/sbin/sendmail /usr/lib/sendmail "$(command -v sendmail 2>/dev/null || true)"; do
    [ -n "$sendmail" ] && [ -x "$sendmail" ] && break
    sendmail=""
  done
  if [ -n "$sendmail" ]; then
    {
      echo "From: $from"
      echo "To: $NOTIFY_EMAIL"
      echo "Subject: $full_subject"
      echo "Content-Type: text/plain; charset=UTF-8"
      echo
      printf '%s\n' "$body"
      echo
      echo "Journal : $LOG_FILE (dernières lignes)"
      tail -n 30 "$LOG_FILE" 2>/dev/null || true
    } | "$sendmail" -t -f "$from" || warn "Envoi de l'alerte e-mail impossible."
  elif command -v mail >/dev/null 2>&1; then
    printf '%s\n' "$body" | mail -s "$full_subject" "$NOTIFY_EMAIL" || warn "Envoi de l'alerte e-mail impossible."
  else
    warn "Ni sendmail ni mail : pas d'alerte e-mail."
  fi
}
