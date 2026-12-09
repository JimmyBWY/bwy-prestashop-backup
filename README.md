# bwy-prestashop-backup

Sauvegarde automatique de boutiques PrestaShop (1.6, 1.7, 8, 9) sur un hébergement mutualisé (cPanel, o2switch…) :

- **base de données** exportée avec `mysqldump` et compressée en `.sql.gz` ;
- **fichiers** de la boutique archivés en `.tar.gz`, sans les caches ni les journaux ;
- copie dans un **dossier du serveur** et envoi sur **Google Drive** (compte de service Google Workspace, via [rclone](https://rclone.org)) ;
- fréquence et **nombre de sauvegardes gardées** réglables séparément pour la base et les fichiers, en local et sur Drive ;
- **chiffrement** AES-256 facultatif, **alerte e-mail** en cas d'échec ;
- sauvegarde manuelle à tout moment : base, fichiers ou les deux.

L'outil est un script bash autonome : il ne charge pas PrestaShop. Il fonctionne même si la boutique est en panne, sans les limites de temps du PHP web.

## Démarrage rapide

```bash
# 1. Installer l'outil (une fois par serveur ; dépôt privé : voir docs/guide.md § 2)
mkdir -p ~/outils && cd ~/outils
git clone https://github.com/JimmyBWY/bwy-prestashop-backup.git
mkdir -p ~/bin && ln -s ~/outils/bwy-prestashop-backup/bin/bwy-backup ~/bin/bwy-backup

# 2. Installer rclone dans ~/.bwy-backup/bin
bwy-backup install-rclone

# 3. Configurer Google Drive (clé JSON du compte de service : voir docs/google-workspace.md)
bwy-backup remote setup

# 4. Configurer un site : quoi sauvegarder, quand, combien en garder
bwy-backup init ~/www/ma-boutique

# 5. Première sauvegarde
bwy-backup run all
```

## Commandes principales

| Commande | Rôle |
| --- | --- |
| `bwy-backup init` | Assistant de configuration d'un site |
| `bwy-backup run db` / `files` / `all` | Sauvegarde immédiate |
| `bwy-backup list` | Sauvegardes présentes en local et sur Drive |
| `bwy-backup status` | Résultat de la dernière sauvegarde |
| `bwy-backup check` | Vérifie base, dossiers et Drive |
| `bwy-backup cron install` | Installe la planification |
| `bwy-backup prune --dry-run` | Montre ce que la rotation supprimerait |
| `bwy-backup fetch <fichier>` / `decrypt <fichier>` | Récupérer une sauvegarde |

Documentation complète : [docs/guide.md](docs/guide.md). Mise en place de Google Drive : [docs/google-workspace.md](docs/google-workspace.md).

## Tests

```bash
TEST_DB_NAME=shop TEST_DB_USER=shopu TEST_DB_PASS='…' tests/smoke.sh
```

Le test crée une fausse boutique, utilise une vraie base MySQL/MariaDB et remplace Google Drive par un dossier local.
