#!/usr/bin/env bash
# Deploy the production site on the VPS (see docs/deploiement.md)
#   ./deploy.sh             update the code, build, migrate if confirmed, restart, check
#   ./deploy.sh --rollback  restart the image of the previous deployment
set -euo pipefail
cd "$(dirname "$0")"

# Overridable for a local test (other project name, extra compose file)
export COMPOSE_FILE="${COMPOSE_FILE:-compose.yaml:compose.prod.yaml}"
ENV_FILE=.env.docker.local
DC=(docker compose --env-file "$ENV_FILE")
PROXY_CONTAINER="${PROXY_CONTAINER:-proxy-caddy-1}"
SITE_HOST="${SITE_HOST:-jphiweb.be}"
# Same name as "image:" in compose.prod.yaml
IMAGE=pixelservices-app-php-prod

fail() {
	echo "deploy: $*" >&2
	exit 1
}

# Restore the image that was running, so that a later "up" does not start an unchecked build
restore_previous() {
	if docker image inspect "$IMAGE:previous" >/dev/null 2>&1; then
		docker tag "$IMAGE:previous" "$IMAGE:latest"
	fi
}

# Home page through the Caddy of the VPS, as a visitor gets it
check() {
	local body
	body=$(docker exec "$PROXY_CONTAINER" wget -qO- \
		--header "Host: $SITE_HOST" --header 'X-Forwarded-Proto: https' \
		http://pixel-php/) || fail "la page d'accueil ne répond pas depuis $PROXY_CONTAINER"
	grep -q "https://$SITE_HOST" <<<"$body" || fail "aucune URL https://$SITE_HOST dans la page d'accueil"
	if grep -q "http://$SITE_HOST" <<<"$body"; then
		fail "la page d'accueil contient des URL http://$SITE_HOST (proxy de confiance ?)"
	fi
	echo "deploy: page d'accueil OK, URL en https://$SITE_HOST"
}

[ -f "$ENV_FILE" ] || fail "$ENV_FILE manque (modèle : .env.docker.example)"

if [ "${1:-}" = "--rollback" ]; then
	docker image inspect "$IMAGE:previous" >/dev/null 2>&1 || fail "pas d'image précédente ($IMAGE:previous)"
	docker tag "$IMAGE:previous" "$IMAGE:latest"
	"${DC[@]}" up -d --wait --no-build
	check
	echo "deploy: image précédente remise en service (une migration déjà lancée n'est pas annulée)"
	exit 0
fi

[ -z "$(git status --porcelain --untracked-files=no)" ] || fail "le dépôt a des modifications locales"

# Same clone on every deployment: the sitemap and HTTP cache read the template dates
git pull --ff-only

if docker image inspect "$IMAGE:latest" >/dev/null 2>&1; then
	docker tag "$IMAGE:latest" "$IMAGE:previous"
fi

"${DC[@]}" build --pull --no-cache php

if ! "${DC[@]}" run --rm --no-deps php php bin/console doctrine:migrations:up-to-date; then
	"${DC[@]}" run --rm --no-deps php php bin/console doctrine:migrations:list
	read -r -p "Lancer ces migrations maintenant ? [o/N] " answer
	if [ "$answer" != "o" ]; then
		restore_previous
		fail "arrêt avant les migrations : le site tourne toujours sur l'image précédente"
	fi
	"${DC[@]}" run --rm --no-deps php php bin/console doctrine:migrations:migrate --no-interaction
fi

# Also recreates messenger, so it consumes with the new code
"${DC[@]}" up -d --wait --no-build
check
echo "deploy: terminé ($(git log -1 --format='%h %s'))"
