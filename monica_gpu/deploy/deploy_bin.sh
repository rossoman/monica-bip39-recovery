#!/usr/bin/env bash
# deploy_bin.sh <IP> <PORT> — БЫСТРЫЙ деплой: копирует готовый GPU-бинарь из bin/
# на под БЕЗ пересборки nvcc (экономит 3-5 мин). Годится только для одинаковых
# карт/образа, под которые бинарь собран: RTX 4090 (sm_89) + образ cuda:12.4.1.
#
# Что делает:
#   1) копирует bin/monica_gpu-linux-sm89 -> /root/bip/monica_gpu/monica_gpu
#   2) копирует bin/kat-linux-sm89        -> /root/bip/monica_gpu/src/validate/kat
#   3) копирует agent.sh                  -> /root/bip/agent.sh
#   4) прогоняет KAT (секунды) — подтверждает, что бинарь исполняется на этой карте
#
# Полную сборку из исходников с проверкой адресов GPU==CPU делает deploy.sh —
# им пользуйся при смене кода/архитектуры GPU. Этот скрипт — для «тех же» подов.
#
# SSH_KEY — путь к ключу (по умолч. ~/.ssh/id_ed25519)
set -euo pipefail
IP="${1:?укажи IP}"; PORT="${2:?укажи PORT}"
KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"   # корень репозитория bip
SSH=(ssh -o StrictHostKeyChecking=accept-new -i "$KEY" -p "$PORT" root@"$IP")
SCP=(scp -o StrictHostKeyChecking=accept-new -i "$KEY" -P "$PORT")

BIN_GPU="$ROOT/bin/monica_gpu-linux-sm89"
BIN_KAT="$ROOT/bin/kat-linux-sm89"
[ -f "$BIN_GPU" ] || { echo "НЕТ $BIN_GPU — сначала собери через deploy.sh и положи в bin/"; exit 1; }

echo "=== готовлю каталоги на поде ==="
"${SSH[@]}" 'mkdir -p /root/bip/monica_gpu/src/validate /root/bip/results'

echo "=== копирую готовый бинарь + kat + agent.sh (без сборки) ==="
"${SCP[@]}" "$BIN_GPU" root@"$IP":/root/bip/monica_gpu/monica_gpu
"${SCP[@]}" "$BIN_KAT" root@"$IP":/root/bip/monica_gpu/src/validate/kat
"${SCP[@]}" "$ROOT/agent.sh" root@"$IP":/root/bip/agent.sh
"${SSH[@]}" 'chmod +x /root/bip/monica_gpu/monica_gpu /root/bip/monica_gpu/src/validate/kat /root/bip/agent.sh'

echo "=== быстрая проверка: KAT на этой карте ==="
"${SSH[@]}" 'cd /root/bip/monica_gpu && ./src/validate/kat </dev/null' || { echo "❌ KAT не прошёл — бинарь не исполняется на этой карте, используй deploy.sh"; exit 1; }

echo
echo "✅ бинарь развёрнут и прошёл KAT. Сборка НЕ запускалась. Воркер НЕ запущен."
echo "   Запуск агента: attach_gpu.sh (или ручной старт agent.sh с -target)."
