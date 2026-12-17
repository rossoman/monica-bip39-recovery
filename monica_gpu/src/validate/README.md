# Кросс-валидация monica_gpu

> 🚨 Это восстановление кошелька. Тихий баг (порядок байт, неверная константа,
> краевой случай редукции) = переберём всё и **пропустим** кошелёк. False-negative
> фатален. Пока валидация не зелёная — ответу GPU «не найдено» верить нельзя.

Три контура защиты, по возрастанию строгости:

## Контур 1 — генератор кандидатов (работает уже сейчас, без GPU)

Доказывает, что порядок перестановок (Heap), шардинг (`-from/-to`), дедуп и 128
валидных 12-х слов побайтово совпадают с CPU-monica.

```bash
make host_selftest
# сравнить фразы с эталоном:
src/validate/host_selftest -words "<11 слов>" -from 0 -to 50 | sort > /tmp/gpu_phr.txt
../monica_rs/monica          -words "<11 слов>" -from 0 -to 50 -out /tmp/cpu
cut -d';' -f1 /tmp/cpu/*/wallets.txt | sort > /tmp/cpu_phr.txt
diff /tmp/gpu_phr.txt /tmp/cpu_phr.txt && echo OK
```

Этот контур **уже проверен** на Маке: фразы совпадают на распределённых словах,
на срединном шарде `[100,103)` и на входе с повторами (дедуп). См. git-историю.

## Контур 2 — примитивы (device KAT, на GPU-боксе)

`kat_device.cu` проверяет SHA-512, Keccak-256, PBKDF2→BIP39-seed и
secp256k1(privkey=1)→G на канонических векторах (см. `vectors.md`).

```bash
make kat          # нужен вендорный secp256k1 (VENDOR.md)
src/validate/kat  # должно вывести ✅ KAT PASSED
```

## Контур 3 — адреса end-to-end (на GPU-боксе, главный)

Сравнивает ПОБАЙТОВО все 4 адреса (legacy/nested/native/eth) GPU против
CPU-monica на реальном диапазоне кандидатов.

```bash
make monica_gpu host_selftest kat
src/validate/cross_check.sh ./monica_gpu ../monica_rs/target/release/monica \
    "abandon ability able about above absent absorb abstract absurd abuse access" 0 50
```

Затем — **большой случайный прогон** (десятки-сотни тысяч кандидатов) на
нескольких разных 11-словных входах. Только после зелёного контура 3 можно
доверять полному перебору и трактовать «не найдено» как настоящий отрицательный
результат.

## Порядок внедрения вендорного secp256k1
См. `../kernels/secp256k1/VENDOR.md`. После вендоринга первым делом гоняем
контур 2 (KAT на privkey=1 → G ловит перепутанный байт-порядок сразу).
