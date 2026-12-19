#!/usr/bin/env bash
set -euo pipefail

mkdir -p data
chmod 700 data
test -f .env || install -m 600 .env.example .env
docker network inspect app_gateway >/dev/null 2>&1 || docker network create app_gateway

docker compose build
docker compose up -d

for i in $(seq 1 15); do
  if curl -fsS http://127.0.0.1:8788/health >/dev/null 2>&1; then
    echo "StudyPal API is healthy on 127.0.0.1:8788"
    exit 0
  fi
  sleep 1
done

docker compose logs --tail=40 studypal
exit 1
