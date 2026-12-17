#!/bin/bash
# Установка и сборка monica (Rust) одной командой. Linux и macOS.
# Запускать из папки monica_rs от пользователя, под которым будет работать бинарь:
#   ./install.sh            обычная сборка под текущую ОС (Linux или macOS)
#   ./install.sh --static   статический бинарь (musl) — ТОЛЬКО Linux: один файл
#                           без зависимостей, переносится на любой Linux x86-64
set -e

cd "$(dirname "$0")"

OS="$(uname -s)"
STATIC=0
[ "$1" = "--static" ] && STATIC=1

# 1. C-компилятор (нужен для secp256k1-sys / ring)
if ! command -v cc >/dev/null 2>&1; then
  echo "📥 Нужен C-компилятор..."
  case "$OS" in
    Linux)
      if   command -v apt-get >/dev/null 2>&1; then sudo apt-get update && sudo apt-get install -y gcc
      elif command -v yum     >/dev/null 2>&1; then sudo yum install -y gcc
      elif command -v apk     >/dev/null 2>&1; then sudo apk add build-base
      else echo "❌ Поставь gcc вручную и запусти снова"; exit 1; fi ;;
    Darwin)
      echo "Ставлю Xcode Command Line Tools..."; xcode-select --install || true
      echo "❌ Заверши установку Xcode CLT в открывшемся окне и запусти ./install.sh снова"; exit 1 ;;
    *) echo "❌ Неизвестная ОС: $OS. Поставь C-компилятор вручную"; exit 1 ;;
  esac
fi

# 2. Rust toolchain (одинаково для Linux и macOS)
if ! command -v cargo >/dev/null 2>&1; then
  echo "📥 Ставлю Rust (rustup)..."
  # --no-modify-path: не трогаем shell-профиль (бывает недоступен на запись);
  # ниже сами подключаем ~/.cargo/env
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
fi
# shellcheck disable=SC1090
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
export PATH="$PATH:$HOME/.cargo/bin"

# 3. Сборка
if [ "$STATIC" -eq 1 ]; then
  if [ "$OS" != "Linux" ]; then
    echo "❌ --static (musl) поддерживается только на Linux."
    echo "   На macOS собери обычный бинарь: ./install.sh (он переносится на Маки той же архитектуры)."
    exit 1
  fi
  echo "📥 Готовлю статическую сборку (musl)..."
  if ! command -v musl-gcc >/dev/null 2>&1; then
    if   command -v apt-get >/dev/null 2>&1; then sudo apt-get install -y musl-tools
    elif command -v apk     >/dev/null 2>&1; then sudo apk add musl-dev
    else echo "❌ Поставь musl-tools (musl-gcc) вручную"; exit 1; fi
  fi
  rustup target add x86_64-unknown-linux-musl
  export CC_x86_64_unknown_linux_musl=musl-gcc
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc
  echo "🔨 Статическая сборка release..."
  cargo build --release --target x86_64-unknown-linux-musl
  cp target/x86_64-unknown-linux-musl/release/monica ./monica
  echo "✅ Готово (статический, один файл, Linux x86-64): $(pwd)/monica"
else
  echo "🔨 Сборка release под $OS ($(uname -m))..."
  cargo build --release
  cp target/release/monica ./monica
  echo "✅ Готово ($OS $(uname -m)): $(pwd)/monica"
fi

echo "Запуск: ./monica -words \"<11 слов>\""
