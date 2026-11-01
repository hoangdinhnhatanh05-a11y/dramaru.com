#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
exec 9>/run/nginx-certbot-renew.lock
flock -n 9 || exit 0
result=0
docker compose --profile tools run --rm certbot renew --non-interactive --no-random-sleep-on-renew || result=$?
python3 bin/sync-certificates.py
docker compose exec -T nginx nginx -t
docker compose exec -T nginx nginx -s reload
exit "$result"
