#!/bin/bash
# Раздача восстановления ОДНОЙ фразы по СВОИМ серверам диапазонами -from/-to.
# Только для своих машин и своего кошелька: без сторонних участников,
# без регистрации, без выплат, без проверки балансов.
#
# Использование:
#   ./cluster.sh "<11 слов через пробел>"
#
# Серверы — в servers.txt (см. servers.txt.example): по строке на сервер:
#   user@host [порт]
#
# Переменные окружения (необязательно):
#   SERVERS_FILE  список серверов (по умолчанию servers.txt)
#   REMOTE_BIN    путь к бинарю на сервере (по умолчанию ~/projects/monica_rs/monica)
#   REMOTE_OUT    папка результатов на сервере (по умолчанию ~/monica_results)
#   EXTRA_ARGS    доп. аргументы бинаря (например "-workers 12 -nice 0")
set -e

WORDS="$1"
[ -z "$WORDS" ] && { echo "Usage: ./cluster.sh \"<11 слов>\""; exit 1; }

SERVERS_FILE="${SERVERS_FILE:-servers.txt}"
REMOTE_BIN="${REMOTE_BIN:-~/projects/monica_rs/monica}"
REMOTE_OUT="${REMOTE_OUT:-~/monica_results}"
EXTRA_ARGS="${EXTRA_ARGS:-}"
TOTAL=39916800   # 11! — всего перестановок

[ -f "$SERVERS_FILE" ] || { echo "Нет файла $SERVERS_FILE (см. servers.txt.example)"; exit 1; }

# читаем серверы: "user@host [порт]", пропуская пустые строки и комментарии
SERVERS=(); PORTS=()
while read -r TARGET PORT _; do
  [ -z "$TARGET" ] && continue
  case "$TARGET" in \#*) continue;; esac
  SERVERS+=("$TARGET"); PORTS+=("${PORT:-22}")
done < "$SERVERS_FILE"

N=${#SERVERS[@]}
[ "$N" -eq 0 ] && { echo "В $SERVERS_FILE нет серверов"; exit 1; }

CHUNK=$(( (TOTAL + N - 1) / N ))
echo "Серверов: $N | всего перестановок: $TOTAL | кусок: ~$CHUNK"

for i in "${!SERVERS[@]}"; do
  TARGET="${SERVERS[$i]}"; PORT="${PORTS[$i]}"
  FROM=$(( i * CHUNK )); TO=$(( FROM + CHUNK ))
  [ "$TO" -gt "$TOTAL" ] && TO=$TOTAL
  [ "$FROM" -ge "$TOTAL" ] && { echo "→ $TARGET — пропуск (серверов больше, чем нужно)"; continue; }
  echo "→ $TARGET [:$PORT]  диапазон [$FROM, $TO)"
  if [ "${DRY_RUN:-0}" = "1" ]; then continue; fi
  ssh -p "$PORT" "$TARGET" \
    "mkdir -p $REMOTE_OUT && nohup $REMOTE_BIN -words '$WORDS' -from $FROM -to $TO -out $REMOTE_OUT $EXTRA_ARGS > $REMOTE_OUT/run_${FROM}_${TO}.log 2>&1 &" </dev/null
done

if [ "${DRY_RUN:-0}" = "1" ]; then
  echo "ℹ️ DRY_RUN: ничего не запущено, показан только план."
else
  echo "✅ Запущено на всех серверах. Результаты и логи — в $REMOTE_OUT на каждом."
  echo "   Прогресс: ssh <сервер> 'tail -f $REMOTE_OUT/run_*.log'"
fi
