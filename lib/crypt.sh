# shellcheck shell=bash
# Chiffrement facultatif des sauvegardes (AES-256, clé dérivée PBKDF2).

CRYPT_OPTS=(-aes-256-cbc -pbkdf2 -iter 200000 -md sha256)

encrypt_stream() {
  openssl enc "${CRYPT_OPTS[@]}" -salt -pass "file:$ENCRYPT_PASSFILE"
}

# bwy-backup decrypt <fichier.enc> [sortie]
cmd_decrypt() {
  parse_opts "$@"
  [ "${#REST[@]}" -ge 1 ] || die "Usage : bwy-backup decrypt <fichier.enc> [sortie]"
  local in="${REST[0]}" out="${REST[1]:-}" pass
  [ -f "$in" ] || die "Fichier introuvable : $in"
  [ -n "$out" ] || out="${in%.enc}"
  [ "$out" != "$in" ] || out="$in.dec"
  [ ! -e "$out" ] || die "Le fichier de sortie existe déjà : $out"

  # Phrase de passe : celle du site si on la trouve, sinon demandée.
  pass=""
  if [ -n "$OPT_CONFIG" ] || [ -n "$OPT_SITE" ] || [ "$(list_site_names 2>/dev/null | wc -l)" -eq 1 ]; then
    ( load_site >/dev/null 2>&1 ) && { load_site >/dev/null 2>&1; pass="$ENCRYPT_PASSFILE"; }
  fi
  if [ -n "$pass" ] && [ -r "$pass" ]; then
    openssl enc -d "${CRYPT_OPTS[@]}" -pass "file:$pass" -in "$in" -out "$out" \
      || { rm -f "$out"; die "Déchiffrement impossible (mauvaise phrase de passe ?)"; }
  else
    openssl enc -d "${CRYPT_OPTS[@]}" -in "$in" -out "$out" \
      || { rm -f "$out"; die "Déchiffrement impossible (mauvaise phrase de passe ?)"; }
  fi
  ok "Déchiffré : $out"
}
