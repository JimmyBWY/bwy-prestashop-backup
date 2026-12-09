# Google Drive : compte de service Google Workspace

Ce guide se fait une seule fois. Il crée un **compte de service**, c'est-à-dire un compte Google « robot » avec une clé JSON, que le serveur utilise pour écrire dans Drive sans mot de passe ni jeton personnel.

> Un compte de service n'a **aucun espace de stockage à lui**. Il ne peut pas remplir « son » Drive : il échoue avec l'erreur `storageQuotaExceeded`. Il doit donc écrire soit dans le Drive d'un utilisateur Workspace (**mode 1**, recommandé pour un dossier `/Backup` dans votre Drive), soit dans un **Drive partagé** (mode 2).

## Étape 1 : projet Google Cloud et API Drive

1. Ouvrez https://console.cloud.google.com/ avec votre compte Workspace (administrateur).
2. Créez un projet avec le sélecteur de projet en haut, puis « Nouveau projet », par exemple `bwy-backup`.
3. Allez dans **API et services > Bibliothèque**, cherchez **Google Drive API** et cliquez sur **Activer**.

## Étape 2 : créer le compte de service et sa clé

1. Allez dans **IAM et administration > Comptes de service** et cliquez sur **Créer un compte de service**.
   - Nom : `bwy-backup`. L'adresse ressemble à `bwy-backup@bwy-backup-123456.iam.gserviceaccount.com`.
   - Aucun rôle n'est nécessaire : cliquez sur **OK**.
2. Ouvrez le compte, onglet **Clés**, puis **Ajouter une clé > Créer une clé > JSON**. Le fichier `.json` est téléchargé.
3. Notez aussi, dans l'onglet **Détails**, l'**ID unique**, un long nombre (aussi appelé « ID client OAuth 2 »).

> **Création de clé refusée** (« Service account key creation is disabled ») : les organisations Google Cloud récentes bloquent les clés par défaut. Allez dans **IAM et administration > Règles d'administration** et cherchez *Disable service account key creation* (`iam.disableServiceAccountKeyCreation`). Pour ce projet, choisissez **Gérer la règle > Remplacer la règle parente > Non appliquée**. Il faut le rôle *Administrateur des règles d'administration* au niveau de l'organisation.

La clé JSON donne accès au Drive : ne l'envoyez pas par e-mail et ne la mettez pas dans un dépôt Git. Gardez-la seulement sur le serveur, dans `~/.bwy-backup/secrets/` (droits 600).

## Étape 3 (mode 1, recommandé) : écrire dans « Mon Drive » d'un utilisateur

Le compte de service agit au nom d'un utilisateur Workspace grâce à la **délégation au niveau du domaine**. Les sauvegardes arrivent dans son Drive, dossier `Backup/…`, et comptent dans son quota.

1. Ouvrez https://admin.google.com/ en super-administrateur.
2. Allez dans **Sécurité > Accès et contrôle des données > Commandes des API**, puis **Gérer la délégation au niveau du domaine**.
3. Cliquez sur **Ajouter**.
   - ID client : l'**ID unique** noté à l'étape 2.
   - Champs d'application OAuth : `https://www.googleapis.com/auth/drive`
4. Cliquez sur **Autoriser**. L'autorisation peut mettre quelques minutes à s'appliquer.

Sur le serveur, `bwy-backup remote setup` vous demandera le mode `1` et l'adresse de l'utilisateur, par exemple votre adresse Workspace.

> Cette délégation donne au compte de service l'accès au Drive de **tout** utilisateur du domaine. La clé JSON doit donc rester confidentielle. Si vous préférez limiter l'accès à un seul espace, utilisez le mode 2.

## Étape 3 bis (mode 2) : écrire dans un Drive partagé

1. Dans Google Drive, ouvrez **Drives partagés > Nouveau**, par exemple `Backup`.
2. Ouvrez **Gérer les membres** et ajoutez l'adresse du compte de service (`…@….iam.gserviceaccount.com`) avec le rôle **Gestionnaire de contenu**.
3. L'ID du Drive partagé est la fin de son URL : `https://drive.google.com/drive/folders/`**`0AbCdEfGhIjKlUk9PVA`**.

Les fichiers appartiennent alors à l'organisation et comptent dans le stockage mutualisé du Workspace.

## Étape 4 : sur le serveur

```bash
# envoyer la clé (gestionnaire de fichiers cPanel ou scp) dans ~/.bwy-backup/secrets/
bwy-backup install-rclone        # si ce n'est pas déjà fait
bwy-backup remote setup          # mode 1 ou 2
bwy-backup remote test --site eclat
```

## Révoquer l'accès

- Supprimez la clé dans Google Cloud (compte de service > Clés), ou le compte de service entier.
- Mode 1 : retirez l'entrée dans la délégation au niveau du domaine.
- Mode 2 : retirez le compte de service des membres du Drive partagé.
