#!/usr/bin/env bash
# Archive the four admin image volumes and send them to OVH Object Storage.
# S3 keys in .env.backup.local (model: .env.backup.example); run nightly by cron.
# See docs/deploiement.md, "Sauvegarde des images".
set -euo pipefail
cd "$(dirname "$0")"

ENV_FILE=.env.backup.local
DEST="ovh:${BACKUP_BUCKET:-vps-jphiweb-sauvegardes}/images"
KEEP_DAYS="${BACKUP_KEEP_DAYS:-30}"
RCLONE_IMAGE=rclone/rclone:1.76.1@sha256:62dae32d3bf7a5d665b6bdb184ae8a154f94a4ef3481de0172d9f25768166134
FOLDERS=(blog topic projets work)

fail() { echo "backup: $*" >&2; exit 1; }
[ -f "$ENV_FILE" ] || fail "$ENV_FILE manquant (modèle : .env.backup.example)"

# A missing volume would be created empty by docker run: check them first
mounts=()
for d in "${FOLDERS[@]}"; do
	docker volume inspect "pixelservices_images_$d" >/dev/null 2>&1 || fail "volume pixelservices_images_$d introuvable"
	mounts+=(-v "pixelservices_images_$d:/images/$d:ro")
done

# Old archives are deleted only after a successful upload
name="images-$(date +%F-%H%M).tar.gz"
docker run --rm --env-file "$ENV_FILE" "${mounts[@]}" --entrypoint sh "$RCLONE_IMAGE" -c "
	set -e
	tar czf /tmp/$name -C /images ${FOLDERS[*]}
	tar tzf /tmp/$name >/dev/null
	rclone -q copyto /tmp/$name $DEST/$name
	rclone -q delete --min-age ${KEEP_DAYS}d $DEST
"
echo "backup: $name envoyé dans $DEST"
