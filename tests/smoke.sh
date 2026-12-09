#!/usr/bin/env bash
# Test de bout en bout, sans Google : le « Drive » est un dossier local (remote rclone de type local).
# Prérequis : rclone, et un serveur MySQL/MariaDB où l'on peut créer une base (variables TEST_DB_*).
#
#   TEST_DB_NAME=shop TEST_DB_USER=shopu TEST_DB_PASS='secret' tests/smoke.sh
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/bwy-backup"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export BWY_BACKUP_HOME="$WORK/home"

: "${TEST_DB_HOST:=localhost}"
: "${TEST_DB_NAME:?TEST_DB_NAME manquant}"
: "${TEST_DB_USER:?TEST_DB_USER manquant}"
: "${TEST_DB_PASS:?TEST_DB_PASS manquant}"

pass=0
check() { if "$@"; then pass=$((pass + 1)); else echo "ÉCHEC : $*" >&2; exit 1; fi; }

# --- Fausse boutique PrestaShop ---
SITE="$WORK/shop"
mkdir -p "$SITE"/{app/config,var/cache/prod,var/logs,img/p/1/2,img/tmp,themes/classic/assets/cache,modules/foo}
php -r '
$p = ["parameters" => [
  "database_host" => $argv[1], "database_port" => "", "database_name" => $argv[2],
  "database_user" => $argv[3], "database_password" => $argv[4], "database_prefix" => "ps_"]];
file_put_contents($argv[5], "<?php return " . var_export($p, true) . ";\n");
' "$TEST_DB_HOST" "$TEST_DB_NAME" "$TEST_DB_USER" "$TEST_DB_PASS" "$SITE/app/config/parameters.php"
echo cache >"$SITE/var/cache/prod/x"
echo log >"$SITE/var/logs/x.log"
echo orig >"$SITE/img/p/1/2/12.jpg"
echo thumb >"$SITE/img/p/1/2/12-home_default.jpg"
echo tmp >"$SITE/img/tmp/x"
echo module >"$SITE/modules/foo/foo.php"
echo cc >"$SITE/themes/classic/assets/cache/a.js"

# --- Configuration du site (sans l'assistant interactif) ---
mkdir -p "$BWY_BACKUP_HOME/sites" "$BWY_BACKUP_HOME/secrets" "$WORK/drive"
cat >"$BWY_BACKUP_HOME/rclone.conf" <<EOF
[gdrive]
type = local
EOF
openssl rand -base64 24 >"$BWY_BACKUP_HOME/secrets/test.passphrase"
cat >"$BWY_BACKUP_HOME/sites/test.conf" <<EOF
SITE_NAME=test
SITE_ROOT=$SITE
PHP_BIN=php
DB_KEEP_LOCAL=2
DB_KEEP_REMOTE=3
FILES_KEEP_LOCAL=1
FILES_KEEP_REMOTE=2
FILES_EXCLUDE_THUMBNAILS=yes
FILES_EXCLUDES_EXTRA=("modules/foo/*.log")
LOCAL_DIR=$WORK/backups
REMOTE_ENABLED=yes
REMOTE_NAME=gdrive
REMOTE_PATH=$WORK/drive/Backup/test
ENCRYPT=no
EOF

check "$BIN" check
check "$BIN" show >/dev/null

# --- Base seule ---
check "$BIN" run db -q
db_file="$(ls "$WORK/backups/db/")"
rm -f "$WORK/drive/Backup/test/db/"*  # repart d'un état propre pour les comptes plus bas
check "$BIN" run db -q
db_file="$(ls -t "$WORK/backups/db/" | head -n1)"
check gzip -t "$WORK/backups/db/$db_file"
check bash -c "gzip -dc '$WORK/backups/db/$db_file' | grep -q 'CREATE TABLE'"
check test -f "$WORK/drive/Backup/test/db/$db_file"

# --- Lecture de parameters.php sans PHP (mot de passe avec ' " et \) ---
sed -i 's|^PHP_BIN=php|PHP_BIN=/nonexistent/php|' "$BWY_BACKUP_HOME/sites/test.conf"
check "$BIN" run db -q --local-only --no-prune
sed -i 's|^PHP_BIN=/nonexistent/php|PHP_BIN=php|' "$BWY_BACKUP_HOME/sites/test.conf"
rm -f "$WORK/backups/db/"*
# --- Aucun fichier d'identifiants temporaire ne doit rester ---
check bash -c "! ls -A '$BWY_BACKUP_HOME/state' | grep -q '^\.my\.'"

# --- Fichiers seuls : exclusions ---
check "$BIN" run files -q
files_file="$(ls "$WORK/backups/files/")"
tar -tzf "$WORK/backups/files/$files_file" >"$WORK/list.txt"
check grep -q './modules/foo/foo.php' "$WORK/list.txt"
check grep -q './img/p/1/2/12.jpg' "$WORK/list.txt"
check bash -c "! grep -q '12-home_default' '$WORK/list.txt'"
check bash -c "! grep -q 'var/cache/prod/x' '$WORK/list.txt'"
check bash -c "! grep -q 'img/tmp/x' '$WORK/list.txt'"
check bash -c "! grep -q 'assets/cache/a.js' '$WORK/list.txt'"

# --- Rotation : 4 sauvegardes de base, on en garde 2 en local et 3 sur le « Drive » ---
for _ in 1 2 3; do sleep 1; "$BIN" run db -q; done
check test "$(ls "$WORK/backups/db" | wc -l)" -eq 2
check test "$(ls "$WORK/drive/Backup/test/db" | wc -l)" -eq 3

# --- --keep : jamais supprimée ---
sleep 1; check "$BIN" run db -q --keep --label "avant maj"
for _ in 1 2 3; do sleep 1; "$BIN" run db -q; done
check bash -c "ls '$WORK/backups/db' | grep -q '_avant-maj-keep.sql.gz'"
check bash -c "ls '$WORK/drive/Backup/test/db' | grep -q '_avant-maj-keep.sql.gz'"
check test "$(ls "$WORK/backups/db" | grep -vc keep)" -eq 2

# --- all + --local-only ---
before="$(ls "$WORK/drive/Backup/test/files" | wc -l)"
sleep 1; check "$BIN" run all -q --local-only
check test "$(ls "$WORK/drive/Backup/test/files" | wc -l)" -eq "$before"

# --- Chiffrement + déchiffrement ---
sed -i "s|^ENCRYPT=no|ENCRYPT=yes\nENCRYPT_PASSFILE=$BWY_BACKUP_HOME/secrets/test.passphrase|" "$BWY_BACKUP_HOME/sites/test.conf"
sleep 1; check "$BIN" run db -q --no-prune
enc="$(ls -t "$WORK/backups/db" | grep '\.enc$' | head -n1)"
check test -n "$enc"
check "$BIN" decrypt "$WORK/backups/db/$enc" "$WORK/clear.sql.gz" -q
check bash -c "gzip -dc '$WORK/clear.sql.gz' | tail -n1 | grep -q 'Dump completed'"

# --- list, status, prune --dry-run, cron show ---
check "$BIN" list >/dev/null
check bash -c "'$BIN' status | grep -q OK"
check "$BIN" prune --dry-run >/dev/null
check bash -c "'$BIN' cron show | grep -q 'run db --site test --quiet'"

# --- Restauration de l'export dans une base de test ---
if mysql -h"$TEST_DB_HOST" -u"$TEST_DB_USER" -p"$TEST_DB_PASS" -e "SELECT 1" >/dev/null 2>&1; then
  gzip -dc "$WORK/clear.sql.gz" | mysql -h"$TEST_DB_HOST" -u"$TEST_DB_USER" -p"$TEST_DB_PASS" "$TEST_DB_NAME"
  check true
fi

echo "OK : $pass vérifications passées"
