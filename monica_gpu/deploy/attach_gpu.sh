#!/usr/bin/env bash
# attach_gpu.sh <IP> <PORT> [WORKER_ID]
#
# Готовит СВЕЖЕКУПЛЕННЫЙ GPU-под к работе в координаторском центре:
#   1) деплой + сборка monica_gpu + проверки (KAT, сверка адресов GPU==CPU)  — deploy.sh
#   2) запуск воркера agent.sh (nohup/setsid) в приватном режиме -target
#
# Приватность: воркер считает диапазоны из центра и сверяет их с целевым
# кошельком. Совпадение пишется ТОЛЬКО локально в OUT/.../found.txt на поде.
# Никаких -api, никаких POST адресов наружу.
#
# Параметры центра берутся из соседнего center.env (вне репозитория):
#   CENTER  — URL центра (http://host:port)
#   TOKEN   — общий токен центра
#   TARGET  — целевой адрес кошелька
#
# Ключ SSH: SSH_KEY (по умолч. ~/.ssh/id_ed25519)
#
# Пример:
#   ./attach_gpu.sh 203.0.113.10 50418 gpu-1
#   ./attach_gpu.sh 203.0.113.11 17740 gpu-2
set -euo pipefail

IP="${1:?укажи IP пода}"
PORT="${2:?укажи SSH-порт пода}"
WID="${3:-gpu-$IP}"

HERE="$(cd "$(dirname "$0")" && pwd)"
KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519}"

if [ ! -f "$HERE/center.env" ]; then
  echo "НЕТ $HERE/center.env — создай его (CENTER=, TOKEN=, TARGET=)"; exit 1
fi
# shellcheck disable=SC1091
source "$HERE/center.env"
: "${CENTER:?center.env: нет CENTER}"
: "${TOKEN:?center.env: нет TOKEN}"
: "${TARGET:?center.env: нет TARGET}"

SSH=(ssh -o StrictHostKeyChecking=accept-new -i "$KEY" -p "$PORT" root@"$IP")

echo "=== 1/3 проверка центра ($CENTER) ==="
curl -fsS -H "Authorization: Bearer $TOKEN" "$CENTER/status" >/dev/null \
  && echo "центр доступен" || { echo "центр НЕ доступен — проверь center.env/сеть"; exit 1; }

echo "=== 2/3 деплой на под $IP:$PORT ==="
if [ "${FAST:-0}" = "1" ]; then
  echo "(FAST=1 — копирую готовый бинарь из bin/, без сборки)"
  SSH_KEY="$KEY" "$HERE/deploy_bin.sh" "$IP" "$PORT"
else
  SSH_KEY="$KEY" "$HERE/deploy.sh" "$IP" "$PORT"
fi

echo "=== 3/3 запуск воркера '$WID' (-target, nohup) ==="
"${SSH[@]}" "mkdir -p /root/bip/results; \
  setsid nohup env \
    CENTER='$CENTER' TOKEN='$TOKEN' WORKER_ID='$WID' \
    BIN=/root/bip/monica_gpu/monica_gpu OUT=/root/bip/results \
    EXTRA_ARGS='-target $TARGET' \
    bash /root/bip/agent.sh > /root/bip/agent.log 2>&1 < /dev/null & \
  sleep 3; echo '--- agent.log ---'; tail -n 5 /root/bip/agent.log"

echo
echo "✅ '$WID' подключён к центру на -target. Смотри панель: $CENTER"
echo "   Логи воркера на поде:   ssh -i $KEY -p $PORT root@$IP 'tail -f /root/bip/agent.log'"
echo "   Если найдётся — файл:    /root/bip/results/**/found.txt (забрать scp'ом)"
