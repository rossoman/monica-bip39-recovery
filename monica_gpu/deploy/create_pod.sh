#!/usr/bin/env bash
# create_pod.sh — создать GPU-под на RunPod (RTX 4090) через REST API.
#
# Лёгкий образ nvidia/cuda:*-devel (есть nvcc), SSH поднимается стартовой
# командой из твоего публичного ключа. Тяжёлый runpod/pytorch НЕ берём — он
# тянется ~15 мин; этот — пара минут.
#
# Переменные окружения:
#   RUNPOD_API_KEY   (обязательно) — ключ RunPod (rpa_...)
#   SSH_PUBKEY_FILE  путь к .pub (по умолчанию ~/.ssh/id_ed25519.pub)
#   CLOUD            SECURE (по умолч.) | COMMUNITY (дешевле, но часто пусто)
#   GPU              имя GPU (по умолч. "NVIDIA GeForce RTX 4090")
#   IMAGE            образ (по умолч. nvidia/cuda:12.4.1-devel-ubuntu22.04)
#   DISK_GB          диск контейнера (по умолч. 40)
#
# Печатает POD_ID. Дальше: deploy.sh (залить+собрать) и wait_ssh.sh (эндпоинт).
set -euo pipefail
: "${RUNPOD_API_KEY:?нужен RUNPOD_API_KEY=rpa_...}"
PUB="${SSH_PUBKEY_FILE:-$HOME/.ssh/id_ed25519.pub}"
CLOUD="${CLOUD:-SECURE}"
GPU="${GPU:-NVIDIA GeForce RTX 4090}"
IMAGE="${IMAGE:-nvidia/cuda:12.4.1-devel-ubuntu22.04}"
DISK_GB="${DISK_GB:-40}"
[ -f "$PUB" ] || { echo "нет ключа: $PUB" >&2; exit 1; }

PUBKEY="$(cat "$PUB")"
BODY="$(PUBKEY="$PUBKEY" CLOUD="$CLOUD" GPU="$GPU" IMAGE="$IMAGE" DISK_GB="$DISK_GB" python3 - <<'PY'
import json, os
start = r'''export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y openssh-server
mkdir -p /run/sshd /root/.ssh
printf '%s\n' "$PUBLIC_KEY" > /root/.ssh/authorized_keys
chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys
sed -i 's/#\?PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
/usr/sbin/sshd
apt-get install -y git curl ca-certificates python3 build-essential || true
sleep infinity'''
print(json.dumps({
  "name": "monica-gpu",
  "computeType": "GPU",
  "cloudType": os.environ["CLOUD"],
  "gpuTypeIds": [os.environ["GPU"]],
  "gpuCount": 1,
  "imageName": os.environ["IMAGE"],
  "containerDiskInGb": int(os.environ["DISK_GB"]),
  "volumeInGb": 0,
  "ports": ["22/tcp"],
  "env": {"PUBLIC_KEY": os.environ["PUBKEY"]},
  "dockerStartCmd": ["bash", "-lc", start],
}))
PY
)"

RESP="$(curl -s -X POST "https://rest.runpod.io/v1/pods" \
  -H "Authorization: Bearer $RUNPOD_API_KEY" \
  -H "Content-Type: application/json" --data-binary "$BODY")"
ID="$(printf '%s' "$RESP" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true)"
if [ -z "$ID" ]; then
  echo "❌ не удалось создать под. Ответ:" >&2; echo "$RESP" >&2
  echo "   (частое: community пуст — попробуй CLOUD=SECURE)" >&2
  exit 1
fi
COST="$(printf '%s' "$RESP" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("costPerHr","?"))' 2>/dev/null)"
echo "✅ под создан: $ID  (~\$$COST/час, образ $IMAGE)"
echo "$ID"
