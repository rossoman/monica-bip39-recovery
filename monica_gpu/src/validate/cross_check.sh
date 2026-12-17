#!/usr/bin/env bash
# cross_check.sh — обязательная кросс-валидация GPU против эталонной CPU-monica.
#
# Доказывает побайтовое совпадение адресов. Пока этот скрипт не зелёный —
# ответу GPU «не найдено» ВЕРИТЬ НЕЛЬЗЯ (риск false-negative = потеря кошелька).
#
# Запускать на GPU-боксе (Linux+NVIDIA), где собраны обе версии.
#
# Usage:
#   cross_check.sh <monica_gpu_bin> <monica_cpu_bin> "<11 слов>" <from> <to>
# Пример:
#   cross_check.sh ./monica_gpu ../monica_rs/target/release/monica \
#       "abandon ability able about above absent absorb abstract absurd abuse access" 0 50
set -euo pipefail

GPU_BIN="${1:?путь к monica_gpu}"
CPU_BIN="${2:?путь к monica CPU}"
WORDS="${3:?11 слов}"
FROM="${4:-0}"
TO="${5:-20}"

HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "рабочий каталог: $TMP"

echo "== Шаг 0: device KAT (примитивы на канонических векторах) =="
if [ -x "$HERE/kat" ]; then
    "$HERE/kat" || { echo "❌ KAT провалился — дальше не идём"; exit 1; }
else
    echo "⚠️  kat не собран (nvcc ... kat_device.cu). Пропускаю KAT, но это НЕ ок для финальной проверки."
fi

echo "== Шаг 1: генератор кандидатов (host vs CPU), фразы =="
# host_selftest должен быть собран: c++ -std=c++17 -O2 -Isrc/host src/validate/host_selftest.cpp -o host_selftest
"$HERE/host_selftest" -words "$WORDS" -from "$FROM" -to "$TO" | sort > "$TMP/host_phrases.txt"
"$CPU_BIN" -words "$WORDS" -from "$FROM" -to "$TO" -out "$TMP/cpu1" >/dev/null 2>&1
cut -d';' -f1 "$(find "$TMP/cpu1" -name wallets.txt | head -1)" | sort > "$TMP/cpu_phrases.txt"
if diff -q "$TMP/host_phrases.txt" "$TMP/cpu_phrases.txt" >/dev/null; then
    echo "✅ фразы совпадают ($(wc -l < "$TMP/host_phrases.txt") шт.)"
else
    echo "❌ фразы РАЗЛИЧАЮТСЯ — генератор кандидатов разошёлся"; diff "$TMP/host_phrases.txt" "$TMP/cpu_phrases.txt" | head; exit 1
fi

echo "== Шаг 2: адреса (GPU -full vs CPU), побайтово =="
"$GPU_BIN" -words "$WORDS" -from "$FROM" -to "$TO" -full -out "$TMP/gpu2" >/dev/null 2>&1
"$CPU_BIN" -words "$WORDS" -from "$FROM" -to "$TO"       -out "$TMP/cpu2" >/dev/null 2>&1
GPU_W="$(find "$TMP/gpu2" -name wallets.txt | head -1)"
CPU_W="$(find "$TMP/cpu2" -name wallets.txt | head -1)"
python3 "$HERE/compare.py" "$GPU_W" "$CPU_W"
echo "✅ ВСЁ ЗЕЛЁНОЕ: адреса GPU == CPU на диапазоне [$FROM,$TO)"
echo "   Прогоните ещё раз на БОЛЬШОЙ случайной выборке (напр. -from 0 -to 100000)"
echo "   прежде чем доверять полному перебору."
