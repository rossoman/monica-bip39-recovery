#!/bin/bash
# Раскатка monica на СВОИ сервера одной командой — с Мака по SSH.
# Копирует готовый статический бинарь (bin/monica-linux-x86_64) + agent.sh.
# Бинарь статический (musl, static-pie) — работает на любом Linux x86_64
# без Rust, gcc и прочего. На серверах нужен только SSH-доступ.
#
# Использование:
#   ./provision.sh                 # все сервера из servers.txt
#   ./provision.sh user@host 10022 # один сервер (порт необязателен, по умолч. 22)
#
# Формат servers.txt: по строке "user@host [порт]"; # и пустые строки игнор.
#
# Бинарь пересобрать (если менял код): см. monica_rs/install.sh --static
# на Linux-машине с musl-tools, затем положи результат в bin/monica-linux-x86_64.
set -u

cd "$(dirname "$0")"
BIN="bin/monica-linux-x86_64"
REMOTE_DIR="~/projects/monica_rs"

[ -f "$BIN" ] || { echo "❌ нет $BIN — собери статический бинарь (monica_rs/install.sh --static)"; exit 1; }

provision_one() {
  local target="$1" port="${2:-22}"
  echo "────────────────────────────────────────"
  echo "📡 $target (порт $port)"

  ssh -p "$port" "$target" "mkdir -p $REMOTE_DIR" || { echo "  ❌ ssh недоступен"; return 1; }
  echo "  📤 копирую бинарь + agent.sh..."
  scp -q -P "$port" "$BIN"      "$target:$REMOTE_DIR/monica"  || { echo "  ❌ scp бинаря"; return 1; }
  scp -q -P "$port" "agent.sh"  "$target:~/projects/agent.sh" || { echo "  ❌ scp agent.sh"; return 1; }
  ssh -p "$port" "$target" "chmod +x $REMOTE_DIR/monica ~/projects/agent.sh" || { echo "  ❌ chmod"; return 1; }

  echo "  ✅ готово: $REMOTE_DIR/monica"
}

if [ $# -ge 1 ]; then
  provision_one "$1" "${2:-22}"
  exit $?
fi

[ -f servers.txt ] || { echo "❌ нет servers.txt (скопируй servers.txt.example)"; exit 1; }

FAIL=0
while read -r host port _; do
  [ -z "$host" ] && continue
  case "$host" in \#*) continue;; esac
  provision_one "$host" "${port:-22}" || FAIL=1
done < servers.txt

echo "════════════════════════════════════════"
[ "$FAIL" -eq 0 ] && echo "🎉 Все сервера готовы" || echo "⚠️ Часть серверов с ошибками — см. вывод выше"
exit $FAIL
