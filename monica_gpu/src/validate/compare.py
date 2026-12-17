#!/usr/bin/env python3
# compare.py — побайтовое сравнение wallets.txt (GPU) и wallets.txt (CPU).
#
# Формат строки эталона: phrase;legacy;nested;native;eth
# Порядок строк недетерминирован (многопоточная запись), поэтому строим
# словарь phrase -> (legacy,nested,native,eth) и сверяем по фразе.
#
# Выход: код 0 если всё совпало; иначе печатает первые расхождения и код 1.
import sys

def load(path):
    d = {}
    with open(path, "r", encoding="utf-8") as f:
        for ln in f:
            ln = ln.rstrip("\n")
            if not ln:
                continue
            parts = ln.split(";")
            if len(parts) < 4:
                continue
            phrase = parts[0]
            addrs = tuple(parts[1:5]) if len(parts) >= 5 else tuple(parts[1:4])
            d[phrase] = addrs
    return d

def main():
    if len(sys.argv) != 3:
        print("usage: compare.py <gpu_wallets.txt> <cpu_wallets.txt>")
        sys.exit(2)
    gpu = load(sys.argv[1])
    cpu = load(sys.argv[2])

    only_gpu = set(gpu) - set(cpu)
    only_cpu = set(cpu) - set(gpu)
    if only_gpu or only_cpu:
        print(f"❌ множества фраз различаются: только GPU={len(only_gpu)}, только CPU={len(only_cpu)}")
        for p in list(only_gpu)[:5]:
            print("  GPU-only:", p)
        for p in list(only_cpu)[:5]:
            print("  CPU-only:", p)
        sys.exit(1)

    mism = 0
    labels = ["legacy", "nested", "native", "eth"]
    for phrase, g in gpu.items():
        c = cpu[phrase]
        if g != c:
            if mism < 10:
                print(f"❌ РАСХОЖДЕНИЕ для фразы: {phrase}")
                for i in range(min(len(g), len(c))):
                    if g[i] != c[i]:
                        print(f"    {labels[i]:7}: GPU={g[i]}  CPU={c[i]}")
            mism += 1

    if mism:
        print(f"\n❌ всего расхождений по адресам: {mism} из {len(gpu)}")
        sys.exit(1)
    print(f"✅ побайтово совпали все {len(gpu)} фраз × адреса")

if __name__ == "__main__":
    main()
