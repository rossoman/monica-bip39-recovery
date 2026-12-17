#!/usr/bin/env bash
# deploy.sh <IP> <PORT> — залить код на под, собрать monica_gpu и прогнать проверки.
#
# Приватный репозиторий НЕ клонируем — пакуем локально и копируем scp'ом.
#   SSH_KEY   путь к приватному ключу (по умолч. ~/.ssh/id_ed25519)
#
# Что делает на поде:
#   1) распаковывает код в /root/bip
#   2) make all (monica_gpu + kat + host_selftest), nvcc в PATH
#   3) КАТ (контур 2) и сверку адресов GPU==CPU (контур 3, 300 фраз)
set -euo pipefail
IP="${1:?укажи IP}"; PORT="${2:?укажи PORT}"
KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519}"
HERE="$(cd "$(dirname "$0")/../.." && pwd)"   # корень репозитория bip
SSH=(ssh -o StrictHostKeyChecking=accept-new -i "$KEY" -p "$PORT" root@"$IP")

echo "=== пакую код ($HERE) ==="
TGZ="$(mktemp -t bip_code.XXXX.tgz)"
tar --exclude='.git' --exclude='target' --exclude='*/target' --exclude='node_modules' \
    --exclude='.DS_Store' --exclude='*/results' -czf "$TGZ" -C "$HERE" monica_gpu monica_rs agent.sh

echo "=== заливаю и распаковываю ==="
scp -o StrictHostKeyChecking=accept-new -i "$KEY" -P "$PORT" "$TGZ" root@"$IP":/root/bip_code.tgz
"${SSH[@]}" 'rm -rf /root/bip && mkdir -p /root/bip && tar xzf /root/bip_code.tgz -C /root/bip 2>/dev/null; chmod +x /root/bip/monica_rs/monica-static-linux-x86_64'
rm -f "$TGZ"

echo "=== сборка ==="
"${SSH[@]}" 'cd /root/bip/monica_gpu && export PATH=/usr/local/cuda/bin:$PATH && make all 2>&1 | grep -viE "warning|Remark|\^|suppress" ; test -x ./monica_gpu && echo BUILD_OK'

echo "=== контур 2: KAT ==="
"${SSH[@]}" 'cd /root/bip/monica_gpu && ./src/validate/kat </dev/null'

echo "=== контур 3: адреса GPU == CPU (300 фраз) ==="
"${SSH[@]}" '
cd /root/bip/monica_gpu
W="abandon ability able about above absent absorb abstract absurd abuse access"
CPU=/root/bip/monica_rs/monica-static-linux-x86_64
rm -rf /tmp/g /tmp/c
./monica_gpu -words "$W" -full -limit 300 -out /tmp/g </dev/null >/dev/null 2>&1
"$CPU"       -words "$W"       -limit 300 -out /tmp/c </dev/null >/dev/null 2>&1
sort "$(find /tmp/g -name wallets.txt|head -1)" > /tmp/g.s
sort "$(find /tmp/c -name wallets.txt|head -1)" > /tmp/c.s
if diff -q /tmp/g.s /tmp/c.s >/dev/null; then echo "✅ АДРЕСА СОВПАЛИ ($(wc -l </tmp/g.s) строк) — можно запускать"; else echo "❌ РАСХОЖДЕНИЕ"; diff /tmp/g.s /tmp/c.s | head; exit 1; fi'

echo
echo "Готово. Реальный запуск (в tmux/nohup):"
echo "  ssh root@$IP -p $PORT -i $KEY"
echo "  cd /root/bip/monica_gpu && nohup ./monica_gpu -words '<11 слов>' \\"
echo "      -target <your-eth-address> > run.log 2>&1 &"
