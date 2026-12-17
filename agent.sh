#!/bin/bash
# Воркер пулл-модели: тянет у центра диапазоны, считает их бинарём и шлёт
# центру heartbeat (чтобы панель видела «онлайн» и скорость).
# Запускать на каждой СВОЕЙ машине (нужен бинарь под её ОС + curl + доступ к центру).
#
# Запуск:
#   CENTER=http://host:8080 TOKEN=secret ./agent.sh
#
# Переменные окружения:
#   CENTER      — URL центра (обязательно), напр. http://1.2.3.4:8080
#   TOKEN       — общий токен (должен совпадать с центром)
#   WORKER_ID   — имя воркера в панели (по умолчанию hostname)
#   BIN         — путь к бинарю (по умолчанию ~/projects/monica_rs/monica)
#   OUT         — папка результатов (по умолчанию ~/monica_results)
#   EXTRA_ARGS  — доп. аргументы бинаря (напр. "-api https://твой-endpoint")
set -e

CENTER="${CENTER:?укажи CENTER=http://host:port}"
TOKEN="${TOKEN:-}"
WORKER_ID="${WORKER_ID:-$(hostname)}"
BIN="${BIN:-$HOME/projects/monica_rs/monica}"
OUT="${OUT:-$HOME/monica_results}"
EXTRA_ARGS="${EXTRA_ARGS:-}"

AUTH=()
[ -n "$TOKEN" ] && AUTH=(-H "Authorization: Bearer $TOKEN")
mkdir -p "$OUT"
SPEEDFILE="$(mktemp)"; echo 0 > "$SPEEDFILE"

# фоновый heartbeat: держит воркер «онлайн» в панели даже пока считается кусок
heartbeat_loop() {
  while true; do
    S="$(cat "$SPEEDFILE" 2>/dev/null || echo 0)"
    curl -fsS "${AUTH[@]}" "$CENTER/heartbeat?id=$WORKER_ID&speed=$S" >/dev/null 2>&1 || true
    sleep 15
  done
}
heartbeat_loop & HB=$!
cleanup() { kill "$HB" 2>/dev/null || true; rm -f "$SPEEDFILE"; }
trap cleanup EXIT

echo "агент '$WORKER_ID': центр=$CENTER бинарь=$BIN"
while true; do
  RESP="$(curl -fsS "${AUTH[@]}" "$CENTER/next?id=$WORKER_ID" 2>/dev/null)" || { echo "центр недоступен, жду 5с..."; sleep 5; continue; }
  case "$RESP" in
    *'"done"'*)   echo "✅ работа закончена"; break;;
    *'"paused"'*) echo "⏸ центр на паузе/без задачи, жду 10с..."; sleep 10; continue;;
    *'"wait"'*)   echo "… всё роздано, жду отстающих 10с..."; sleep 10; continue;;
  esac
  WORDS="$(printf '%s' "$RESP" | sed -n 's/.*"words": *"\([^"]*\)".*/\1/p')"
  FROM="$(printf '%s' "$RESP" | sed -n 's/.*"from": *\([0-9]*\).*/\1/p')"
  TO="$(printf '%s' "$RESP" | sed -n 's/.*"to": *\([0-9]*\).*/\1/p')"
  IDX="$(printf '%s' "$RESP" | sed -n 's/.*"idx": *\([0-9]*\).*/\1/p')"
  EPOCH="$(printf '%s' "$RESP" | sed -n 's/.*"epoch": *\([0-9]*\).*/\1/p')"
  if [ -z "$FROM" ] || [ -z "$TO" ] || [ -z "$WORDS" ]; then
    echo "странный ответ центра: $RESP"; sleep 5; continue
  fi
  echo "кусок #$IDX [$FROM, $TO)"
  # у каждого куска своя подпапка, чтобы прогоны не затёрли друг друга
  # shellcheck disable=SC2086
  LOG="$("$BIN" -words "$WORDS" -from "$FROM" -to "$TO" -out "$OUT/c_${FROM}_${TO}" $EXTRA_ARGS)"
  printf '%s\n' "$LOG" | sed -n 's/.*Средняя скорость: *\([0-9]*\).*/\1/p' | tail -1 > "$SPEEDFILE"
  # сообщить центру, что кусок готов — чтобы его не выдали повторно
  curl -fsS "${AUTH[@]}" "$CENTER/done?idx=$IDX&epoch=$EPOCH" >/dev/null 2>&1 || true
done
