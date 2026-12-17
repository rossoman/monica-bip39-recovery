#!/usr/bin/env python3
# Генерирует src/host/wordlist_data.h из BIP39 wordlist (2048 слов, en).
# Источник — тот же файл, что include_str! использует в monica_rs/src/wordlist.txt,
# чтобы индексы слов на GPU совпадали байт-в-байт с эталонной CPU-версией.
#
# Использование:
#   python3 tools/gen_wordlist.py ../monica_rs/src/wordlist.txt src/host/wordlist_data.h
import sys

def main():
    src = sys.argv[1] if len(sys.argv) > 1 else "../monica_rs/src/wordlist.txt"
    dst = sys.argv[2] if len(sys.argv) > 2 else "src/host/wordlist_data.h"

    with open(src, "r", encoding="utf-8") as f:
        words = [ln.strip() for ln in f if ln.strip()]

    if len(words) != 2048:
        raise SystemExit(f"Ожидалось 2048 слов, получено {len(words)} в {src}")

    maxlen = max(len(w) for w in words)      # BIP39 en: 8
    stride = maxlen + 1                       # +1 под NUL-терминатор

    lines = []
    lines.append("// АВТОСГЕНЕРИРОВАНО tools/gen_wordlist.py — не редактировать вручную.")
    lines.append("// BIP39 english wordlist (2048 слов). Индексы идентичны monica_rs.")
    lines.append("#pragma once")
    lines.append("#include <stdint.h>")
    lines.append("")
    lines.append(f"#define BIP39_WORD_COUNT 2048")
    lines.append(f"#define BIP39_WORD_STRIDE {stride}  // maxlen({maxlen}) + 1 (NUL)")
    lines.append("")
    lines.append("// Плоский массив: слово i занимает [i*STRIDE .. i*STRIDE+STRIDE), NUL-терминирован.")
    lines.append("static const char BIP39_WORDS[BIP39_WORD_COUNT * BIP39_WORD_STRIDE] = {")
    for w in words:
        padded = w + "\0" * (stride - len(w))
        cells = ",".join(str(ord(c)) for c in padded)
        lines.append(f"    {cells}, // {w}")
    lines.append("};")
    lines.append("")
    lines.append("// Длина каждого слова в байтах (без NUL).")
    lines.append("static const uint8_t BIP39_WORD_LEN[BIP39_WORD_COUNT] = {")
    row = []
    for i, w in enumerate(words):
        row.append(str(len(w)))
        if len(row) == 24:
            lines.append("    " + ",".join(row) + ",")
            row = []
    if row:
        lines.append("    " + ",".join(row) + ",")
    lines.append("};")
    lines.append("")

    with open(dst, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print(f"OK: {dst} ({len(words)} слов, stride={stride})")

if __name__ == "__main__":
    main()
