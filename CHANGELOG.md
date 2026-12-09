# Changelog

## 1.0.0 (2026-12-09)

- Première version : sauvegarde base (`mysqldump`) et fichiers (`tar.gz`) de PrestaShop 1.6 à 9.
- Assistant `init` : fréquence et nombre de sauvegardes gardées, séparément pour la base et les fichiers, en local et sur Drive.
- Envoi sur Google Drive via rclone et un compte de service Workspace (Mon Drive par délégation, ou Drive partagé).
- Commandes `run db|files|all`, `list`, `status`, `prune`, `fetch`, `decrypt`, `check`, `cron show|install|remove`.
- Chiffrement AES-256 facultatif, alertes e-mail, verrou par site, priorité basse.
