#!/bin/bash
# Runs on the Lightsail instance through SSH (sent by .github/workflows/cd-lightsail.yml).
# The workflow passes IMAGE, SITE_NAME, AUTH_HASH, GHCR_USER and GHCR_TOKEN.
set -euo pipefail
cd /opt/app

# Log in to GHCR with the job's short-lived token; log out at the end so nothing stays on disk.
echo "$GHCR_TOKEN" | docker login ghcr.io -u "$GHCR_USER" --password-stdin >/dev/null
trap 'docker logout ghcr.io >/dev/null' EXIT

docker pull "$IMAGE"

# The compose file and Caddyfile ship inside the image, so they match the code.
docker run --rm "$IMAGE" cat /app/deploy/compose.yml > compose.yml
docker run --rm "$IMAGE" cat /app/deploy/Caddyfile > Caddyfile

# The login password hash comes from the GitHub secret LIGHTSAIL_AUTH_HASH (never in the repo).
umask 077
{
  printf "IMAGE=%s\n" "$IMAGE"
  printf "SITE_NAME=%s\n" "$SITE_NAME"
  printf "AUTH_USER=demo\n"
  printf "AUTH_HASH='%s'\n" "$AUTH_HASH" # single quotes: compose keeps the $ signs as-is
} > .env

docker compose pull --quiet
docker compose up -d --remove-orphans
docker image prune -f
docker compose ps
