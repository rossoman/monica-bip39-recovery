#!/usr/bin/env bash
# wait_ssh.sh <POD_ID> — ждать, пока под отдаст SSH-эндпоинт (publicIp + порт 22).
# Печатает "IP PORT" в stdout и строку "ssh ..." в stderr. Таймаут ~15 мин.
#   RUNPOD_API_KEY обязателен.
set -euo pipefail
: "${RUNPOD_API_KEY:?нужен RUNPOD_API_KEY}"
ID="${1:?укажи POD_ID}"
KEYFILE="${SSH_KEY:-$HOME/.ssh/id_ed25519}"
for i in $(seq 1 75); do
  J="$(curl -s "https://rest.runpod.io/v1/pods/$ID" -H "Authorization: Bearer $RUNPOD_API_KEY")"
  read IP PORT < <(printf '%s' "$J" | python3 -c '
import sys,json
d=json.load(sys.stdin); pm=d.get("portMappings") or {}
print((d.get("publicIp") or "-"), pm.get("22","-"))' 2>/dev/null || echo "- -")
  if [ "$IP" != "-" ] && [ "$PORT" != "-" ]; then
    echo "ssh root@$IP -p $PORT -i $KEYFILE" >&2
    echo "$IP $PORT"
    exit 0
  fi
  sleep 12
done
echo "TIMEOUT: под не отдал SSH за ~15 мин" >&2
exit 1
