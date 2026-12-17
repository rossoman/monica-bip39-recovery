#!/usr/bin/env bash
# pod_ctl.sh — управление подом RunPod: статус / пауза / старт / убить / SSH.
#
#   RUNPOD_API_KEY=... ./pod_ctl.sh <команда> <POD_ID>
#
# Команды:
#   status  <id>   показать состояние, цену, SSH-эндпоинт
#   stop    <id>   пауза: GPU-биллинг стоп, платишь только за диск (~$0.007/час).
#                  Собранный код на диске сохраняется. IP/порт после старта меняются.
#   start   <id>   разбудить из паузы
#   ssh     <id>   напечатать готовую строку ssh (IP/порт берутся из API)
#   rm      <id>   УБИТЬ под (terminate): диск стирается, оплата ноль. Необратимо.
set -euo pipefail
: "${RUNPOD_API_KEY:?нужен RUNPOD_API_KEY}"
CMD="${1:?status|stop|start|ssh|rm}"; ID="${2:?укажи POD_ID}"
KEYFILE="${SSH_KEY:-$HOME/.ssh/id_ed25519}"
API="https://rest.runpod.io/v1/pods"
AUTH=(-H "Authorization: Bearer $RUNPOD_API_KEY")

get() { curl -s "${AUTH[@]}" "$API/$ID"; }
case "$CMD" in
  status)
    get | python3 -c '
import sys,json
d=json.load(sys.stdin); pm=d.get("portMappings") or {}
print("id:       ", d.get("id"))
print("name:     ", d.get("name"))
print("status:   ", d.get("desiredStatus"))
print("cost/hr:  ", d.get("costPerHr"))
print("image:    ", d.get("imageName"))
ip=d.get("publicIp") or "-"; p=pm.get("22","-")
print("ssh:      ", (f"root@{ip} -p {p}") if ip!="-" and p!="-" else "(эндпоинт ещё не готов)")'
    ;;
  stop)   curl -s -X POST "${AUTH[@]}" "$API/$ID/stop"  -w "\nHTTP %{http_code}\n"; echo "⏸  пауза. GPU-оплата остановлена, диск сохранён.";;
  start)  curl -s -X POST "${AUTH[@]}" "$API/$ID/start" -w "\nHTTP %{http_code}\n"; echo "▶️  запуск. Подожди SSH: wait_ssh.sh $ID (IP/порт меняются!).";;
  rm)     curl -s -X DELETE "${AUTH[@]}" "$API/$ID" -w "\nHTTP %{http_code}\n"; echo "🗑  под убит. Оплата ноль, диск стёрт.";;
  ssh)
    get | python3 -c '
import sys,json
d=json.load(sys.stdin); pm=d.get("portMappings") or {}
ip=d.get("publicIp") or "-"; p=pm.get("22","-")
print(f"ssh root@{ip} -p {p} -i '"$KEYFILE"'" if ip!="-" and p!="-" else "эндпоинт не готов")'
    ;;
  *) echo "неизвестная команда: $CMD" >&2; exit 1;;
esac
