# Guide de bwy-prestashop-backup

Version 1.0.0

## Sommaire

1. [Principe](#1-principe)
2. [Installation sur le serveur](#2-installation-sur-le-serveur)
3. [Configurer Google Drive](#3-configurer-google-drive)
4. [Configurer un site : `init`](#4-configurer-un-site--init)
5. [Lancer une sauvegarde : `run`](#5-lancer-une-sauvegarde--run)
6. [Planification : `cron`](#6-planification--cron)
7. [Consulter : `list`, `status`, `show`, `check`](#7-consulter--list-status-show-check)
8. [Rotation : `prune`](#8-rotation--prune)
9. [Restaurer une sauvegarde](#9-restaurer-une-sauvegarde)
10. [Référence du fichier de configuration](#10-référence-du-fichier-de-configuration)
11. [Exemples](#11-exemples)
12. [Dépannage](#12-dépannage)

---

## 1. Principe

Pour chaque site configuré, l'outil produit deux types de sauvegardes :

| Type | Contenu | Fichier |
| --- | --- | --- |
| `db` | export complet de la base (`mysqldump --single-transaction`, sans bloquer la boutique) | `SITE_db_AAAAMMJJ-HHMMSS.sql.gz` |
| `files` | dossier de la boutique, sans caches ni journaux | `SITE_files_AAAAMMJJ-HHMMSS.tar.gz` |

Les fichiers chiffrés finissent par `.enc`. Une sauvegarde lancée avec `--label` ou `--keep` porte ce libellé dans son nom, par exemple `eclat_db_20261209-143000_avant-maj-keep.sql.gz`.

Chaque sauvegarde est :

1. créée dans le dossier local `LOCAL_DIR/db/` ou `LOCAL_DIR/files/`, d'abord sous un nom en `.part`, puis renommée une fois vérifiée ;
2. envoyée sur Google Drive dans `REMOTE_PATH/db/` ou `REMOTE_PATH/files/` ;
3. suivie de la rotation : on garde les N plus récentes en local et les M plus récentes sur Drive.

Contrôles automatiques : l'export de la base doit se terminer par `-- Dump completed`, l'archive gzip est testée, et rclone compare l'empreinte MD5 du fichier envoyé sur Drive.

Tout ce qui appartient à l'outil se trouve dans `~/.bwy-backup` (variable `BWY_BACKUP_HOME` pour en changer) :

```
~/.bwy-backup/
├── bin/rclone              rclone installé par « install-rclone »
├── rclone.conf             accès Google Drive
├── sites/SITE.conf         configuration de chaque site
├── secrets/                clé du compte de service, phrases de passe (droits 600)
├── logs/SITE.log           journal de chaque site
└── state/                  verrous et résultat des dernières sauvegardes
```

Exclusions par défaut, relatives à la racine du site : `var/cache`, `var/logs`, `var/sessions`, `app/cache`, `app/logs`, `img/tmp`, le contenu de `cache/smarty/compile`, `cache/smarty/cache`, `cache/cachefs`, `cache/purifier`, `cache/sandbox`, `cache/tcpdf`, `themes/*/cache` et `themes/*/assets/cache`, ainsi que `error_log` à la racine. Le dossier de sauvegarde local est aussi exclu s'il se trouve dans le site.

---

## 2. Installation sur le serveur

Prérequis, présents sur o2switch et la plupart des hébergements cPanel : bash 4 ou plus, `mysqldump`, `mysql`, `tar`, `gzip`, `curl` et `unzip`, plus `openssl` si les sauvegardes sont chiffrées. PHP est facultatif : il sert seulement à lire `parameters.php`, et la version CLI par défaut suffit.

Connectez-vous en SSH (o2switch : cPanel > Terminal, ou `ssh utilisateur@serveur`).

### Récupérer l'outil

Le dépôt est privé : il faut s'authentifier pour le cloner. Deux façons de faire :

**A. Avec un jeton GitHub, recommandé pour les mises à jour**

Sur GitHub, ouvrez Settings > Developer settings > Fine-grained tokens. Créez un jeton limité au dépôt `bwy-prestashop-backup`, avec la permission *Contents : Read-only*.

```bash
mkdir -p ~/outils && cd ~/outils
git clone https://JimmyBWY:LE_JETON@github.com/JimmyBWY/bwy-prestashop-backup.git
cd bwy-prestashop-backup
git remote set-url origin https://github.com/JimmyBWY/bwy-prestashop-backup.git   # retire le jeton de la config
```

Pour mettre à jour plus tard : `git pull https://JimmyBWY:LE_JETON@github.com/JimmyBWY/bwy-prestashop-backup.git`.

**B. Avec l'archive ZIP**

Sur GitHub, utilisez Code > Download ZIP. Envoyez l'archive avec le gestionnaire de fichiers cPanel dans `~/outils`, puis :

```bash
cd ~/outils && unzip bwy-prestashop-backup-main.zip && mv bwy-prestashop-backup-main bwy-prestashop-backup
chmod +x bwy-prestashop-backup/bin/bwy-backup
```

### Rendre la commande disponible

```bash
mkdir -p ~/bin
ln -s ~/outils/bwy-prestashop-backup/bin/bwy-backup ~/bin/bwy-backup
# si ~/bin n'est pas dans le PATH :
echo 'export PATH="$HOME/bin:$PATH"' >> ~/.bashrc && . ~/.bashrc
bwy-backup --version
```

### Installer rclone

```bash
bwy-backup install-rclone
```

rclone est téléchargé depuis downloads.rclone.org dans `~/.bwy-backup/bin/rclone`, sans droits administrateur. Si `rclone` est déjà dans le PATH, l'outil l'utilise et cette étape est inutile. Relancez la commande pour mettre rclone à jour.

---

## 3. Configurer Google Drive

À faire une seule fois par serveur. Le pas à pas côté Google (projet Cloud, compte de service, délégation Workspace) est dans [google-workspace.md](google-workspace.md).

1. Envoyez la clé JSON du compte de service sur le serveur, **hors du dossier web**, par exemple dans `~/.bwy-backup/secrets/` avec le gestionnaire de fichiers cPanel.
2. Lancez :

```bash
bwy-backup remote setup
```

| Question | Réponse |
| --- | --- |
| Chemin du fichier JSON | par exemple `~/.bwy-backup/secrets/cle.json` (copié en `secrets/gdrive-service-account.json`) |
| Mode | `1` = « Mon Drive » d'un utilisateur Workspace (dossier `/Backup` de votre Drive) ; `2` = Drive partagé |
| Adresse de l'utilisateur (mode 1) | l'adresse Workspace dont le Drive reçoit les sauvegardes |
| ID du Drive partagé (mode 2) | la fin de l'URL du Drive partagé |

L'accès est enregistré sous le nom `gdrive` dans `~/.bwy-backup/rclone.conf`. Pour un deuxième compte Google, utilisez `bwy-backup remote setup autre-nom`, puis `REMOTE_NAME=autre-nom` dans la config du site.

Pour tester l'écriture dans le dossier Drive d'un site :

```bash
bwy-backup remote test --site eclat
```

---

## 4. Configurer un site : `init`

```bash
bwy-backup init [DOSSIER_DU_SITE] [--site NOM]
```

L'assistant pose les questions dans cet ordre. Appuyez sur Entrée pour garder la valeur entre crochets.

1. **Dossier de la boutique**, par exemple `/home2/gbru8717/eclatcosmetics`.
2. **Nom court** du site, par exemple `eclat`. Il sert dans les noms de fichiers et les options `--site`.
3. **Commande PHP**, `php` par défaut. Elle sert à lire `app/config/parameters.php` (ou `config/settings.inc.php` en 1.6). Les identifiants de la base y sont relus à chaque sauvegarde, donc un changement de mot de passe dans PrestaShop est pris en compte automatiquement. Si la lecture échoue, l'assistant demande les identifiants et range le mot de passe dans `secrets/SITE.dbpass`.
4. **Base de données** : la fréquence, au choix aucune, toutes les heures, tous les jours, chaque semaine ou chaque mois. Ensuite l'heure, le jour si besoin, et le **nombre de sauvegardes gardées sur le serveur et sur Drive** (0 = toutes).
5. **Fichiers** : les mêmes questions, plus l'exclusion facultative des miniatures produits (`img/p/**/12-home_default.jpg`…). Exclure les miniatures réduit beaucoup l'archive. Après une restauration, il faut alors les régénérer (BO > Design > Images > Régénérer les miniatures).
6. **Dossier local**, `~/backups/NOM` par défaut. Choisissez un dossier hors du dossier web.
7. **Google Drive** : oui ou non, puis le dossier de destination, `Backup/NOM` par défaut. L'assistant propose d'installer rclone et de configurer l'accès si ce n'est pas déjà fait.
8. **Chiffrement** : si vous l'activez, une phrase de passe est générée et affichée **une seule fois**. Copiez-la dans votre gestionnaire de mots de passe : sans elle, aucune restauration n'est possible si le serveur est perdu.
9. **Alerte e-mail** : une adresse, et quand prévenir (`failure` = en cas d'échec, `always` = à chaque sauvegarde).

L'assistant enregistre ensuite `~/.bwy-backup/sites/NOM.conf`, lance `check`, puis propose d'installer la planification.

Relancez `bwy-backup init --site NOM` pour modifier un site : les valeurs actuelles sont proposées par défaut. Vous pouvez aussi éditer le fichier `.conf` à la main (voir la [référence](#10-référence-du-fichier-de-configuration)) puis relancer `bwy-backup cron install` si les horaires ont changé.

---

## 5. Lancer une sauvegarde : `run`

```bash
bwy-backup run db      [options]   # base de données seule
bwy-backup run files   [options]   # fichiers seuls
bwy-backup run all     [options]   # base puis fichiers, même horodatage
```

| Option | Effet |
| --- | --- |
| `--site NOM` | site à sauvegarder (facultatif s'il n'y en a qu'un) |
| `--config FICHIER` | utiliser un fichier de configuration précis |
| `--local-only` | ne pas envoyer sur Google Drive |
| `--no-prune` | ne pas appliquer la rotation après cette sauvegarde |
| `--keep` | ajoute `-keep` au nom : jamais supprimée par la rotation |
| `--label TEXTE` | ajoute un libellé au nom, par exemple `--label avant-maj-9.2` |
| `-q`, `--quiet` | n'affiche que les erreurs (utilisé par cron) |
| `-v`, `--verbose` | détail des commandes (tar, rclone…) |

Exemples :

```bash
bwy-backup run all --site eclat                                   # sauvegarde complète maintenant
bwy-backup run db --site eclat --keep --label avant-maj-module    # point de retour avant une mise à jour
bwy-backup run files --site eclat --local-only                    # archive locale seulement
```

Une seule sauvegarde tourne à la fois par site : si une autre est en cours, la commande attend qu'elle se termine (2 h au plus). Les sauvegardes tournent en priorité basse (`nice` et `ionice`) pour ne pas ralentir la boutique (`USE_NICE=no` pour désactiver).

En cas d'échec, la commande s'arrête avec le code 1 et l'alerte e-mail part si elle est configurée. Si seul l'envoi sur Drive échoue, la copie locale est gardée.

---

## 6. Planification : `cron`

```bash
bwy-backup cron show    --site eclat   # affiche les lignes à copier dans cPanel
bwy-backup cron install --site eclat   # les écrit dans la crontab (remplace celles du site)
bwy-backup cron remove  --site eclat   # les retire
```

`cron install` encadre les lignes du site par `# BEGIN bwy-backup:eclat` et `# END bwy-backup:eclat`, et ne touche pas au reste de la crontab. Les tâches installées ainsi apparaissent dans cPanel > Tâches cron.

Pour les saisir à la main dans cPanel, lancez `cron show` puis recopiez, pour chaque ligne, les 5 premiers champs dans « Paramètres communs » et le reste dans « Commande ».

Avec `--quiet`, seules les erreurs sont affichées : cPanel les envoie par e-mail à l'adresse renseignée en haut de la page Tâches cron. Le détail de chaque sauvegarde est toujours écrit dans `~/.bwy-backup/logs/SITE.log`.

Pour changer une fréquence : relancez `bwy-backup init --site NOM`, ou modifiez `DB_SCHEDULE`, `DB_TIME`… dans le `.conf`, puis lancez `bwy-backup cron install --site NOM`.

---

## 7. Consulter : `list`, `status`, `show`, `check`

```bash
bwy-backup sites                     # sites configurés
bwy-backup show   --site eclat       # configuration lisible (sans secrets)
bwy-backup status --site eclat       # dernier résultat base / fichiers
bwy-backup list   --site eclat       # sauvegardes en local et sur Drive, avec tailles
bwy-backup list db --remote          # seulement la base, seulement sur Drive
bwy-backup check  --site eclat       # commandes, connexion à la base, dossier local, Drive
tail -n 50 ~/.bwy-backup/logs/eclat.log
```

---

## 8. Rotation : `prune`

Après chaque sauvegarde réussie, l'outil garde les `DB_KEEP_LOCAL` / `FILES_KEEP_LOCAL` sauvegardes les plus récentes en local et les `DB_KEEP_REMOTE` / `FILES_KEEP_REMOTE` les plus récentes sur Drive. Il supprime les plus anciennes, sauf celles marquées `-keep`. La valeur `0` garde tout.

```bash
bwy-backup prune --site eclat --dry-run    # ce qui serait supprimé
bwy-backup prune --site eclat              # applique la rotation
bwy-backup prune db --local                # seulement la base, seulement en local
```

Sur Drive, les fichiers supprimés passent par la corbeille, vidée automatiquement par Google après 30 jours. Pendant ce temps, ils comptent dans le quota. Avec `REMOTE_USE_TRASH=no`, la suppression est définitive et immédiate.

Pour supprimer une sauvegarde `-keep`, faites-le à la main, dans le dossier local ou dans Drive.

---

## 9. Restaurer une sauvegarde

> Conseil : restaurez d'abord dans une **base de test** ou un **dossier à part** pour vérifier, avant d'écraser la boutique en ligne.

### 9.1 Récupérer le fichier

Si la sauvegarde n'est plus en local :

```bash
bwy-backup list --site eclat --remote
bwy-backup fetch eclat_db_20261209-031500.sql.gz --site eclat     # → ~/backups/eclat/db/
```

Vous pouvez aussi la télécharger depuis l'interface de Google Drive.

### 9.2 Déchiffrer (fichiers `.enc`)

```bash
bwy-backup decrypt ~/backups/eclat/db/eclat_db_20261209-031500.sql.gz.enc --site eclat
```

La phrase de passe du site est utilisée automatiquement. Sur un autre ordinateur, sans l'outil :

```bash
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 \
  -in eclat_db_20261209-031500.sql.gz.enc -out eclat_db_20261209-031500.sql.gz
# la phrase de passe est demandée
```

### 9.3 Restaurer la base

Créez d'abord une base vide de test dans cPanel > Bases de données MySQL, puis :

```bash
gunzip -c eclat_db_20261209-031500.sql.gz | mysql -u UTILISATEUR -p NOM_DE_LA_BASE
```

Avec phpMyAdmin, l'onglet Importer accepte directement le `.sql.gz`, dans la limite de taille d'envoi de l'hébergement.

Pour remplacer la base de la boutique, faites la même commande sur la base de production, boutique en maintenance. L'export contient des `DROP TABLE` : les tables existantes sont remplacées. Videz ensuite le cache (`var/cache`).

### 9.4 Restaurer les fichiers

```bash
mkdir ~/restauration && tar -xzf eclat_files_20261206-041500.tar.gz -C ~/restauration
# vérifier, puis recopier tout ou partie :
rsync -a ~/restauration/ /home2/gbru8717/eclatcosmetics/
```

Les caches se reconstruisent seuls. Si les miniatures étaient exclues : BO > Design > Images > Régénérer les miniatures.

---

## 10. Référence du fichier de configuration

Fichier : `~/.bwy-backup/sites/SITE.conf`. C'est un script bash : écrivez `NOM=valeur`, et mettez des guillemets autour des valeurs qui contiennent des espaces.

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `SITE_NAME` | nom du fichier | nom court, utilisé dans les noms de fichiers |
| `SITE_ROOT` | (obligatoire) | dossier de la boutique |
| `PHP_BIN` | `php` | PHP utilisé pour lire `parameters.php` (repli sans PHP si absent) |
| `DB_SOURCE` | `prestashop` | `prestashop` = identifiants lus dans la config de la boutique ; `manual` = variables ci-dessous |
| `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER` | | identifiants si `DB_SOURCE=manual` |
| `DB_PASSWORD_FILE` | | fichier contenant le mot de passe (`manual`) |
| `DB_DUMP_EXTRA_OPTS` | | options en plus pour `mysqldump`, par exemple `--ignore-table=base.ps_connections` |
| `DB_SCHEDULE` | `daily` | `none`, `hourly`, `daily`, `weekly` ou `monthly` |
| `DB_TIME` | `03:15` | heure HH:MM (`hourly` : seules les minutes comptent) |
| `DB_WEEKDAY` | `0` | jour de la semaine pour `weekly` (0 = dimanche, 1 = lundi…) |
| `DB_MONTHDAY` | `1` | jour du mois pour `monthly` (1 à 28) |
| `DB_KEEP_LOCAL` | `7` | nombre de sauvegardes de base gardées en local (0 = toutes) |
| `DB_KEEP_REMOTE` | `30` | nombre gardé sur Drive (0 = toutes) |
| `FILES_SCHEDULE`, `FILES_TIME`, `FILES_WEEKDAY`, `FILES_MONTHDAY` | `weekly`, `04:15`, `0`, `1` | même chose pour les fichiers |
| `FILES_KEEP_LOCAL` | `2` | archives de fichiers gardées en local |
| `FILES_KEEP_REMOTE` | `8` | archives de fichiers gardées sur Drive |
| `FILES_EXCLUDE_THUMBNAILS` | `no` | `yes` = ne pas sauvegarder les miniatures `img/p/**/*-*` |
| `FILES_EXCLUDES_EXTRA` | `()` | exclusions en plus, relatives à `SITE_ROOT`, jokers acceptés : `FILES_EXCLUDES_EXTRA=("var/import" "*.zip" "modules/*/logs")` |
| `LOCAL_DIR` | `~/backups/SITE` | dossier local des sauvegardes |
| `COMPRESS_LEVEL` | `6` | niveau gzip de 1 (rapide) à 9 (plus petit) ; `pigz` est utilisé s'il est installé |
| `USE_NICE` | `yes` | priorité processeur et disque basse |
| `REMOTE_ENABLED` | `yes` | envoyer sur Google Drive |
| `REMOTE_NAME` | `gdrive` | nom de l'accès dans `rclone.conf` |
| `REMOTE_PATH` | `Backup/SITE` | dossier dans Drive (créé s'il n'existe pas) |
| `REMOTE_USE_TRASH` | `yes` | la rotation passe par la corbeille Drive |
| `ENCRYPT` | `no` | `yes` = chiffrer avant d'écrire (local et Drive) |
| `ENCRYPT_PASSFILE` | `secrets/SITE.passphrase` | fichier de la phrase de passe |
| `NOTIFY_EMAIL` | | adresse des alertes |
| `NOTIFY_ON` | `failure` | `failure`, `always` ou `never` |
| `NOTIFY_FROM` | `utilisateur@serveur` | expéditeur des alertes |

Variable d'environnement : `BWY_BACKUP_HOME` (dossier de l'outil, `~/.bwy-backup` par défaut).

---

## 11. Exemples

### Boutique en production

La base chaque nuit et les fichiers chaque dimanche :

```
DB_SCHEDULE=daily    DB_TIME=03:15   DB_KEEP_LOCAL=7   DB_KEEP_REMOTE=30
FILES_SCHEDULE=weekly FILES_TIME=04:15 FILES_WEEKDAY=0 FILES_KEEP_LOCAL=2 FILES_KEEP_REMOTE=8
```

Cela fait 30 jours d'historique de base et 2 mois d'historique de fichiers sur Drive.

### Sauvegarde ponctuelle d'une boutique qu'on ne sauvegarde plus

Cas de l'ancienne boutique PrestaShop 1.7 d'Eclat : une dernière sauvegarde complète, gardée pour toujours, sans planification.

```bash
bwy-backup init /home2/gbru8717/public_html --site eclat-ancienne-1.7
#   fréquence base : 0 (aucune), fréquence fichiers : 0 (aucune)
#   dossier Drive : Backup/eclat-ancienne-1.7
bwy-backup run all --site eclat-ancienne-1.7 --keep --label derniere-sauvegarde
bwy-backup list --site eclat-ancienne-1.7
```

### Avant une mise à jour de PrestaShop ou d'un module

```bash
bwy-backup run all --site eclat --keep --label avant-maj-9.2
```

---

## 12. Dépannage

| Symptôme | Piste |
| --- | --- |
| `Config PrestaShop introuvable` | `SITE_ROOT` doit être le dossier qui contient `app/` (1.7+) ou `config/` (1.6) |
| `Connexion à la base impossible` | lancez `bwy-backup check -v` ; vérifiez `parameters.php` ; sinon passez en `DB_SOURCE=manual` |
| `Access denied … PROCESS privilege` | inoffensif avec `--no-tablespaces` (déjà utilisé) ; sinon ajoutez l'option dans `DB_DUMP_EXTRA_OPTS` |
| `Export de la base incomplet` | `mysqldump` a été coupé (mémoire, délai) : relancez avec `-v` et consultez le journal |
| `rclone introuvable` | `bwy-backup install-rclone` |
| `Google Drive inaccessible` / `403` | délégation au niveau du domaine non autorisée ou scope incorrect, ou compte de service absent du Drive partagé (voir google-workspace.md) |
| `storageQuotaExceeded` | un compte de service n'a pas d'espace à lui : utilisez le mode 1 (Mon Drive d'un utilisateur) ou un Drive partagé, jamais le Drive du compte de service |
| Rien ne se passe à l'heure prévue | `crontab -l` ; vérifiez le chemin de `bwy-backup` ; consultez le journal et l'e-mail des tâches cron |
| `Des fichiers ont changé pendant l'archivage` | simple avertissement : un fichier a été modifié pendant la lecture (site en ligne) |
| Archives trop grosses | `FILES_EXCLUDE_THUMBNAILS=yes`, exclusions supplémentaires, ou moins d'archives gardées en local |
