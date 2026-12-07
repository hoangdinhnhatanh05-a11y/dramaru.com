#!/usr/bin/env bash
# Rebuild static SEO pages (/serial/<slug>/, /zhanry/<slug>/, /, /catalog/, sitemap.xml)
# on the VPS directly from local Kong (http://127.0.0.1:8000), sync atomically into
# /srv/dramaru.com/web-domain, and notify Yandex + Bing via IndexNow for newly added URLs.
#
# Usage:
#   deploy/scripts/rebuild-web-seo.sh               # rebuild & ping IndexNow only for new/changed URLs
#   deploy/scripts/rebuild-web-seo.sh --ping-all    # rebuild & submit full URL list to IndexNow

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SEO_DIR="${SEO_DIR:-/srv/dramaru.com/seo}"
WEB_TARGET="${WEB_TARGET:-/srv/dramaru.com/web-domain}"
CONFIG_FILE="${SEO_CONFIG_FILE:-$SEO_DIR/config.prod.json}"
NODE_IMAGE="${SEO_NODE_IMAGE:-node:24-alpine}"
CATALOG_API="${SEO_CATALOG_API:-http://127.0.0.1:8000}"
LOCK_FILE="$SEO_DIR/rebuild.lock"
PING_ALL=false

for arg in "$@"; do
  case "$arg" in
    --ping-all) PING_ALL=true ;;
    *) echo "Unknown arg: $arg" >&2; exit 2 ;;
  esac
done

mkdir -p "$SEO_DIR/node_modules" "$SEO_DIR/stage"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "Another SEO rebuild is already running; skipping."
  exit 0
fi

if [[ ! -f "$CONFIG_FILE" ]]; then
  echo "Missing $CONFIG_FILE (copy public config.prod.json there first)." >&2
  exit 1
fi

# Install web devDependencies once into $SEO_DIR/node_modules when package-lock changes.
LOCK_HASH="$(sha256sum "$REPO_DIR/web/package-lock.json" | awk '{print $1}')"
INSTALLED_HASH="$(cat "$SEO_DIR/.pkg-lock.sha256" 2>/dev/null || true)"
if [[ "$LOCK_HASH" != "$INSTALLED_HASH" || ! -d "$SEO_DIR/node_modules/markdown-it" ]]; then
  echo "==> Installing web build dependencies into $SEO_DIR/node_modules"
  docker run --rm \
    -v "$REPO_DIR/web/package.json:/tmp/pkg/package.json:ro" \
    -v "$REPO_DIR/web/package-lock.json:/tmp/pkg/package-lock.json:ro" \
    -v "$SEO_DIR/node_modules:/tmp/pkg/node_modules" \
    -w /tmp/pkg \
    "$NODE_IMAGE" \
    npm ci --ignore-scripts --no-audit --no-fund
  printf '%s\n' "$LOCK_HASH" > "$SEO_DIR/.pkg-lock.sha256"
fi

# Save previous manifest before rebuilding so IndexNow submits only newly discovered URLs.
PREV_MANIFEST="$SEO_DIR/prev-manifest.json"
if [[ -f "$WEB_TARGET/seo-manifest.json" ]]; then
  cp "$WEB_TARGET/seo-manifest.json" "$PREV_MANIFEST"
else
  rm -f "$PREV_MANIFEST"
fi

rm -rf "$SEO_DIR/stage"
mkdir -p "$SEO_DIR/stage"

echo "==> Building static SEO bundle via $NODE_IMAGE (catalog API: $CATALOG_API)"
docker run --rm \
  --network host \
  -v "$REPO_DIR/web/build.mjs:/work/web/build.mjs:ro" \
  -v "$REPO_DIR/web/seo.mjs:/work/web/seo.mjs:ro" \
  -v "$REPO_DIR/web/package.json:/work/web/package.json:ro" \
  -v "$REPO_DIR/web/config.example.json:/work/web/config.example.json:ro" \
  -v "$REPO_DIR/web/src:/work/web/src:ro" \
  -v "$REPO_DIR/docs/legal:/work/docs/legal:ro" \
  -v "$SEO_DIR/node_modules:/work/web/node_modules:ro" \
  -v "$CONFIG_FILE:/work/config.prod.json:ro" \
  -v "$SEO_DIR/stage:/work/out" \
  -w /work/web \
  "$NODE_IMAGE" \
  node build.mjs --config /work/config.prod.json --catalog-api "$CATALOG_API" --out /work/out/dist

BUILT_DIR="$SEO_DIR/stage/dist"
for req in index.html robots.txt sitemap.xml seo-manifest.json; do
  if [[ ! -s "$BUILT_DIR/$req" ]]; then
    echo "Build output missing required file: $req" >&2
    exit 1
  fi
done

# Preserve world-readable permissions for Nginx container (read-only volume mount).
chmod -R a+rX "$BUILT_DIR"
rsync -a --delete "$BUILT_DIR/" "$WEB_TARGET/"
echo "==> Synced static site to $WEB_TARGET"

# Notify Yandex & Bing via IndexNow if INDEXNOW_KEY is configured and URLs changed (or --ping-all).
python3 - "$CONFIG_FILE" "$PREV_MANIFEST" "$WEB_TARGET/seo-manifest.json" "$PING_ALL" <<'PY'
import json, sys, urllib.request, urllib.parse

cfg_path, prev_path, cur_path, ping_all_flag = sys.argv[1:5]
ping_all = ping_all_flag == 'true'
cfg = json.load(open(cfg_path, encoding='utf-8'))
key = (cfg.get('INDEXNOW_KEY') or '').strip()
site = (cfg.get('SITE_URL') or '').rstrip('/')
if not key or not site or cfg.get('SEO_INDEXABLE') is not True:
    print('==> IndexNow skipped (INDEXNOW_KEY or SEO_INDEXABLE not enabled)')
    sys.exit(0)

cur = json.load(open(cur_path, encoding='utf-8'))
cur_urls = cur.get('urls') or []
prev_urls = set()
try:
    prev_urls = set(json.load(open(prev_path, encoding='utf-8')).get('urls') or [])
except Exception:
    pass

changed = cur_urls if (ping_all or not prev_urls) else [u for u in cur_urls if u not in prev_urls]
if not changed:
    print('==> IndexNow: no new URLs to submit')
    sys.exit(0)

host = urllib.parse.urlparse(site).netloc
payload = json.dumps({
    'host': host,
    'key': key,
    'keyLocation': f'{site}/{key}.txt',
    'urlList': changed[:1000],
}).encode('utf-8')

for endpoint in ('https://yandex.com/indexnow', 'https://api.indexnow.org/indexnow'):
    req = urllib.request.Request(endpoint, data=payload, headers={'Content-Type': 'application/json; charset=utf-8'}, method='POST')
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            print(f'==> IndexNow {endpoint}: HTTP {resp.status} ({len(changed)} URLs)')
    except Exception as e:
        print(f'==> IndexNow {endpoint} warning: {e}')
PY
