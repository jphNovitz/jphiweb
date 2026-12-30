# Déploiement de jphiweb.be

Le site tourne sur le VPS dans un conteneur FrankenPHP, derrière le Caddy du VPS (`proxy-caddy-1`, réseau Docker `proxy`). Ce Caddy gère le HTTPS et transmet les requêtes en HTTP simple au conteneur `php`, sous le nom `pixel-php`. La base reste la MariaDB d'OVH.

| Fichier | Rôle |
|---|---|
| `compose.yaml` + `compose.prod.yaml` | services `php` et `messenger`, volumes d'images, réseau `proxy` |
| `.env.docker.local` | secrets, sur le VPS seulement, lus par Compose avec `--env-file` (modèle : `.env.docker.example`) |
| `deploy.sh` | déploiement courant et retour arrière |
| `backup-images.sh` + `.env.backup.local` | sauvegarde nocturne des images vers OVH Object Storage (modèle des clés : `.env.backup.example`) |

Les secrets suivent la même méthode que les autres projets (gai_carabiniers) et que la doc de [Symfony Docker](https://github.com/dunglas/symfony-docker/blob/main/docs/production.md) : Compose les lit dans `.env.docker.local` grâce à [`--env-file`](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/), et `compose.prod.yaml` les injecte avec `${VAR:?Set VAR}`. Une valeur obligatoire absente ou vide arrête Compose avec son nom. Avec `--env-file`, Compose ne lit pas le `.env` du projet.

Pour les commandes manuelles, dans le dossier du dépôt sur le VPS :

```bash
export COMPOSE_FILE=compose.yaml:compose.prod.yaml
```

Sans cette variable, `docker compose` lance la configuration de développement. Toutes les commandes ci-dessous passent `--env-file .env.docker.local`.

## Premier déploiement

Le site actuel reste en ligne pendant toutes ces étapes. Les deux sites partagent la même base : un message de contact envoyé depuis le nouveau est un vrai message.

1. **Base OVH** : autoriser l'IP du VPS dans le panneau OVH, et vérifier que les sauvegardes de la base sont actives.
2. **Mémoire** : `free -h` et `nproc`. La première construction demande au moins 2 Go libres. Régler ensuite `FRANKENPHP_CONFIG` et `FRANKENPHP_WORKER_CONFIG` dans `compose.prod.yaml` (`max_threads` × `memory_limit` doit rester sous la mémoire disponible).
3. **Nom unique sur le réseau `proxy`** : `grep -rn "php:" /srv/proxy/conf` ne doit viser aucun service appelé `php`. Le Caddy du VPS vise `pixel-php`.
4. **Code et secrets** :
   ```bash
   git clone <url du dépôt> pixelservices && cd pixelservices
   cp .env.docker.example .env.docker.local && chmod 600 .env.docker.local
   ```
   Remplir `.env.docker.local`. Mettre **entre guillemets simples** toute valeur qui contient un `$` (hash du mot de passe admin, mot de passe de la base) : sinon Docker la coupe au `$`. Le hash admin se génère sur ta machine, dans le conteneur de dev :
   ```bash
   docker compose exec php php bin/console security:hash-password
   ```
5. **Construire et démarrer `php` seul**, sans `messenger` :
   ```bash
   docker compose --env-file .env.docker.local build --pull --no-cache php
   docker compose --env-file .env.docker.local run --rm --no-deps php php bin/console doctrine:migrations:up-to-date
   docker compose --env-file .env.docker.local up -d --wait php
   ```
6. **Images** : copier les quatre dossiers depuis le serveur actuel, puis les rendre à `www-data` (l'utilisateur du conteneur) :
   ```bash
   for d in blog topic projets work; do
     docker compose --env-file .env.docker.local cp "/chemin/des/anciennes/images/$d/." "php:/app/public/images/$d/"
   done
   docker compose --env-file .env.docker.local exec -u root php chown -R www-data:www-data /app/public/images/blog /app/public/images/topic /app/public/images/projets /app/public/images/work
   ```
7. **Mails en attente** : compter la file avant de démarrer `messenger`, car il envoie tout ce qu'elle contient.
   ```bash
   docker compose --env-file .env.docker.local exec php php bin/console dbal:run-sql "SELECT queue_name, COUNT(*) FROM messenger_messages GROUP BY queue_name"
   docker compose --env-file .env.docker.local up -d --wait messenger
   ```
8. **Test sur un sous-domaine temporaire** : ajouter ce bloc dans `/srv/proxy/conf`, faire pointer le sous-domaine vers le VPS, puis recharger le Caddy du VPS (par exemple `docker exec proxy-caddy-1 caddy reload --config /etc/caddy/Caddyfile`) :
   ```caddyfile
   test.jphiweb.be {
   	header X-Robots-Tag "noindex, nofollow"
   	reverse_proxy pixel-php:80
   }
   ```
   Vérifier : accueil, admin, envoi d'une image, message de contact, sitemap en `https://`.
9. **Bascule** : ajouter `jphiweb.be` dans le Caddy du VPS, puis changer le DNS. Caddy obtient le certificat seulement une fois le DNS pointé vers le VPS : prévoir une courte coupure. Retirer ensuite le bloc du sous-domaine temporaire.
   ```caddyfile
   jphiweb.be {
   	reverse_proxy pixel-php:80
   }
   ```
10. **Contrôles finaux** sur `https://jphiweb.be` : canoniques et sitemap en `https://`, une image `.webp` servie en `image/webp`, un message de contact reçu, une image envoyée dans l'admin qui survit à un `./deploy.sh`.

## Déploiement courant

Après avoir fusionné le travail dans `main` et l'avoir poussé :

```bash
cd pixelservices && ./deploy.sh
```

Le script, dans l'ordre :

1. s'arrête si `.env.docker.local` manque ou si le dépôt a des modifications locales ;
2. récupère le code (`git pull --ff-only`) ;
3. garde l'image en service sous l'étiquette `previous` ;
4. reconstruit l'image (`--pull --no-cache`) ;
5. vérifie les migrations : s'il en reste, il les liste et demande confirmation (voir plus bas) ;
6. redémarre `php` et `messenger` sur la nouvelle image ;
7. vérifie la page d'accueil en passant par le Caddy du VPS, et s'arrête en erreur si une URL sort en `http://`.

Toujours garder le même clone : le sitemap et le cache HTTP lisent la date des templates, et un nouveau clone les mettrait toutes à la date du jour.

## Migrations

Elles ne se lancent jamais au démarrage. `deploy.sh` les détecte avant de redémarrer le site :

- répondre `o` : elles sont lancées, puis le site redémarre sur la nouvelle image ;
- toute autre réponse : arrêt, et le site reste sur l'image précédente.

Pendant les quelques secondes entre la migration et le redémarrage, l'ancien code tourne sur le nouveau schéma. Pour une migration qui casse l'ancien code, prévoir une courte coupure.

## Retour arrière

- **Après un déploiement raté** : `./deploy.sh --rollback` remet en service l'image du déploiement précédent. Une migration déjà lancée n'est pas annulée : la défaire à la main si l'ancien code ne la supporte pas (`doctrine:migrations:migrate prev`).
- **Après la bascule** : remettre l'ancien DNS. L'ancien hébergement reste actif jusqu'à ce que tu décides de l'arrêter. Les images envoyées entre-temps sont à recopier.

Pas de `docker image prune` ni de `docker system prune` global : le VPS héberge d'autres sites.

## Sauvegarde des images

Les images envoyées par l'admin vivent dans quatre volumes Docker (`pixelservices_images_blog`, `_topic`, `_projets`, `_work` : le nom du projet est fixé par `name:` dans `compose.prod.yaml`). `docker compose down` les garde. **`docker compose down -v` les efface.** La base est sauvegardée par OVH, pas les images : `backup-images.sh` en envoie chaque nuit une archive vers OVH Object Storage, dans une autre région que le VPS.

| Élément | Valeur |
|---|---|
| Bucket | `vps-jphiweb-sauvegardes`, région RBX (Roubaix), classe Standard 1-AZ, privé |
| Utilisateur S3 | `vps-jphiweb-sauvegarde` (projet Public Cloud OVH) |
| Archives | `images/images-AAAA-MM-JJ-HHMM.tar.gz`, gardées 30 jours (`BACKUP_KEEP_DAYS`) |
| Outil | image Docker officielle de [rclone](https://rclone.org/s3/#ovhcloud), version figée dans le script |

Le script lit les volumes en lecture seule (le site reste en ligne), vérifie l'archive avant l'envoi et ne supprime les anciennes archives qu'après un envoi réussi.

### Mise en place

1. Créer le fichier des clés, puis y ajouter la clé d'accès et la clé secrète de l'utilisateur S3, **sans guillemets** :
   ```bash
   install -m 600 .env.backup.example .env.backup.local
   nano .env.backup.local
   ```
2. Premier lancement à la main :
   ```bash
   ./backup-images.sh
   ```
3. Tâche planifiée, chaque nuit à 3 h 15 (`crontab -e`) :
   ```
   15 3 * * * /srv/sites/jphiweb/backup-images.sh >> $HOME/backup-images.log 2>&1
   ```

Commandes rclone à la main (lister, télécharger), depuis le dossier du dépôt :

```bash
mkdir -p ~/restauration
R="docker run --rm --env-file .env.backup.local -v $HOME/restauration:/data rclone/rclone:1.76.1"
$R -q ls ovh:vps-jphiweb-sauvegardes/images
```

### Restauration

1. Télécharger une archive (la liste est donnée par la commande ci-dessus) :
   ```bash
   $R -q copy ovh:vps-jphiweb-sauvegardes/images/images-AAAA-MM-JJ-HHMM.tar.gz /data
   ```
2. La remettre dans les volumes :
   ```bash
   docker compose --env-file .env.docker.local exec -T -u root php tar xzf - -C /app/public/images < ~/restauration/images-AAAA-MM-JJ-HHMM.tar.gz
   docker compose --env-file .env.docker.local exec -u root php chown -R www-data:www-data /app/public/images/blog /app/public/images/topic /app/public/images/projets /app/public/images/work
   ```

Sauvegarde ponctuelle sur le VPS, sans Object Storage :

```bash
mkdir -p ~/sauvegardes
docker compose --env-file .env.docker.local exec -T php tar czf - -C /app/public/images blog topic projets work > ~/sauvegardes/images-$(date +%F).tar.gz
```

## Mettre à jour les versions

Les images de base sont figées par version exacte et par empreinte (digest) dans le `Dockerfile`, `compose.override.yaml` et `backup-images.sh` (rclone). Elles ne se mettent donc pas à jour seules : surveiller les versions de sécurité de FrankenPHP, PHP et Debian.

1. Choisir la nouvelle version, de préférence le dernier correctif de la branche en cours.
2. Relever son empreinte : `docker buildx imagetools inspect dunglas/frankenphp:<tag>`, ligne `Digest:`.
3. Remplacer le tag et l'empreinte, reconstruire en local, lancer les tests, puis déployer.

## Fuite mémoire en mode worker

Si la mémoire du conteneur `php` grimpe au fil des requêtes, activer `FRANKENPHP_LOOP_MAX` dans `compose.prod.yaml` : chaque worker redémarre après ce nombre de requêtes.
