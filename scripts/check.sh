#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

project="check-$(date +%s)-$$-$RANDOM"
stage="Запуск"
started=0
export APP_PORT=0

# Отдельный проект и свободный порт, чтобы не затронуть основной запуск.
dc() {
    docker compose -p "$project" -f compose.yaml --env-file .env.example "$@"
}

cleanup() {
    code=$?
    trap - EXIT
    if [ "$code" -ne 0 ]; then
        echo "ОШИБКА: $stage" >&2
    fi
    if [ "$started" -eq 1 ]; then
        dc down -v --remove-orphans --rmi local --timeout 30 || code=1
    fi
    exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ready() {
    address=$(dc port app 8000)
    url="http://127.0.0.1:${address##*:}"
    deadline=$((SECONDS + 60))
    until curl --noproxy '*' -fsS --connect-timeout 2 --max-time 5 "$url/readyz" >/dev/null 2>&1; do
        [ "$SECONDS" -lt "$deadline" ] || return 1
        sleep 1
    done
}

count() {
    body=$(curl --noproxy '*' -fsS --connect-timeout 2 --max-time 5 -X "$1" "$url$2")
    value=$(printf '%s' "$body" | dc exec -T app python -c \
        'import json, sys; print(json.load(sys.stdin)["count"])')
    echo "$1 $2: count=$value, ожидается $3"
    [ "$value" = "$3" ]
}

status() {
    code=$(curl --noproxy '*' -sS --connect-timeout 2 --max-time 5 \
        -o /dev/null -w '%{http_code}' -X "$1" "$url$2")
    echo "$1 $2: HTTP $code, ожидается $3"
    [ "$code" = "$3" ]
}

docker compose version
docker info >/dev/null
started=1
dc up -d --build --wait --wait-timeout 60
ready

stage="Начальный счётчик и три POST"
echo "$stage"
count GET / 0
for n in 1 2 3; do
    count POST /increment "$n"
done
count GET / 3

stage="Пересоздание только приложения"
echo "$stage"
dc up -d --no-deps --force-recreate app
ready
count GET / 3

stage="Сохранение данных после down/up"
echo "$stage"
dc down
dc up -d --wait --wait-timeout 60
ready
count GET / 3

stage="Отключение и запуск Redis"
echo "$stage"
dc stop redis
status GET /healthz 200
status GET /readyz 503
status POST /increment 503
dc start redis
ready
count GET / 3
count POST /increment 4

stage="Резервная копия"
echo "$stage"
mkdir -p backups
dc stop app
dc stop redis
redis_id=$(dc ps -a -q redis)
[ "$(docker inspect -f '{{.State.ExitCode}}' "$redis_id")" = 0 ]
# Redis остановлен. Копируем весь /data с владельцами и правами.
dc run --rm --no-deps -T --user 0 --entrypoint tar redis \
    -czpf - -C /data . > "backups/$project.tar.gz"
echo "Копия: backups/$project.tar.gz"

stage="Удаление тестового проекта вместе с volumes"
echo "$stage"
dc down -v --remove-orphans --rmi local --timeout 30
started=0
echo "PASS"
