#!/usr/bin/env bash
# Export the server pack and publish it to the homelab: rsync, compose build + up, check.
# Usage: deploy/deploy.sh   (away from home: DEPLOY_SSH_OPTS="-o HostName=<tailnet ip>")
set -euo pipefail

cd "$(dirname "$0")/.."
HOST="${DEPLOY_HOST:-homelab}"
SSH=(ssh ${DEPLOY_SSH_OPTS:-})
REMOTE_DIR="fronte-berico"
URL="https://fronte.davideghiotto.it"
GODOT="${GODOT:-godot}"

echo "› export server pack"
mkdir -p build/server
"$GODOT" --headless --path . --import >/dev/null 2>&1 || true
"$GODOT" --headless --path . --export-pack "Linux Server" build/server/fronte-berico.pck >/dev/null 2>&1
test -s build/server/fronte-berico.pck
cp server/Dockerfile build/server/Dockerfile

echo "› upload to $HOST:~/$REMOTE_DIR"
"${SSH[@]}" "$HOST" "mkdir -p ~/$REMOTE_DIR/server ~/$REMOTE_DIR/site"
# --inplace: nginx.conf is bind-mounted as a single file, which follows the inode.
rsync -az --inplace -e "${SSH[*]}" deploy/compose.yml deploy/nginx.conf "$HOST:~/$REMOTE_DIR/"
rsync -az -e "${SSH[*]}" build/server/Dockerfile build/server/fronte-berico.pck "$HOST:~/$REMOTE_DIR/server/"
rsync -az --delete -e "${SSH[*]}" deploy/site/ "$HOST:~/$REMOTE_DIR/site/"

echo "› build server image, (re)start"
"${SSH[@]}" "$HOST" "cd ~/$REMOTE_DIR && docker compose build -q game && docker compose up -d --remove-orphans --wait web && docker compose up -d --force-recreate game && docker compose exec -T web nginx -s reload"

echo "› verify"
for i in $(seq 1 30); do
  "${SSH[@]}" "$HOST" "docker logs fronte-berico-game 2>&1 | grep -q 'server ready'" && break
  sleep 3
done
"${SSH[@]}" "$HOST" "docker logs fronte-berico-game 2>&1 | grep -E 'server ready|nav:|cover:' | tail -3"
"${SSH[@]}" "$HOST" "curl -fsS -o /dev/null -w 'local  %{http_code}\n' http://127.0.0.1:8805/ && curl -s -o /dev/null -w 'ws     %{http_code} (101 = ok)\n' -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' --max-time 3 http://127.0.0.1:8805/ws || true"
curl -fsS -o /dev/null -w "public %{http_code}\n" "$URL/" || echo "public check failed (tunnel/DNS?)"
echo "✓ $URL  (client: wss://fronte.davideghiotto.it/ws)"
