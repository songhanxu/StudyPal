#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p data
chown -R 1000:1000 data
chmod 750 data
test -f .env || install -m 600 .env.example .env

if ! docker compose version >/dev/null 2>&1; then
  echo '未检测到 docker compose 插件，正在自动安装 docker-compose-plugin...'
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update && apt-get install -y docker-compose-plugin
  else
    echo '请先手动安装 Docker Compose v2 插件' >&2
    exit 1
  fi
fi
docker compose version >/dev/null

docker network inspect app_gateway >/dev/null 2>&1 || docker network create app_gateway

docker compose build
docker compose up -d --force-recreate

for i in $(seq 1 15); do
  if curl -fsS http://127.0.0.1:8788/health >/dev/null 2>&1; then
    echo "StudyPal API is healthy on 127.0.0.1:8788"
    exit 0
  fi
  sleep 1
done

docker compose logs --tail=40 studypal
exit 1
