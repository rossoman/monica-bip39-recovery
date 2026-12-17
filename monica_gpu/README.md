# monica_gpu — GPU (CUDA) версия генератора monica

GPU-порт перебора `monica`: по 11 известным BIP39-словам (утерян порядок и 12-е
слово) перебирает все перестановки × 128 валидных 12-х слов (~5,11 млрд
кандидатов), деривит адреса BTC (Legacy/Nested/Native SegWit) и ETH и в режиме
`-target` ищет **свой** кошелёк. Легальная задача — восстановление собственного
кошелька владельцем.

Цель: на одной RTX 4090 закрыть весь перебор за ~1–3 часа (вместо ~3–4 дней на
CPU-кластере). Узкое место — PBKDF2-HMAC-SHA512 (2048 итераций на фразу, ~99%
времени), оно и уезжает на GPU.

> **CPU-версия `monica_rs/` — эталон корректности. Её не трогаем.** monica_gpu
> обязана давать побайтово те же адреса (см. «Корректность»).

## Статус

Каркас написан на уровне исходника и **ревьюабелен**. Сборка и отладка — на
арендованном GPU-боксе (Linux + NVIDIA): на машине разработки NVIDIA-GPU и
`nvcc` нет. Что уже проверено прямо сейчас (без GPU): **генератор кандидатов
побайтово совпадает с CPU-monica** (порядок Heap, шардинг, дедуп, 128 валидных
12-х слов) — см. `src/validate/` (контур 1).

Что осталось сделать на GPU-боксе (отмечено в коде/доке, не «по мелочи»):
1. Вставить вендорный secp256k1 GPU-кернел — `src/kernels/secp256k1/VENDOR.md`.
2. Собрать и прогнать все три контура валидации — `src/validate/README.md`.
3. Профилировать и оптимизировать горячий PBKDF2/SHA-512 (подсказки в коде).

## Архитектура

```
Хост (CPU)                           GPU
──────────                           ───
permute.hpp: Heap-перестановки  ──┐
+ 128 валидных 12-х слов          │  батч uint16-индексов (мизер по PCIe)
+ шардинг -from/-to, дедуп        ├─────────────────────────────────▶ monica_kernel:
                                  │                                     фраза из словаря (constant)
main.cu: стриминг батчей,         │                                     → PBKDF2-HMAC-SHA512 ×2048
парсинг флагов, запись результата │                                     → BIP32 master (HMAC-SHA512)
                               ◀──┘  found-индексы / строки адресов      → деривация путей
                                                                         → secp256k1 pubkey (ВЕНДОР)
                                                                         → адреса (base58/bech32/keccak)
                                                                         → сверка с target
```

По PCIe летят только индексы слов (2 байта на слово). Весь счёт — на GPU.

### Структура

```
monica_gpu/
├── include/common.cuh              типы u256, endian-хелперы, константы путей
├── src/kernels/
│   ├── sha512.cuh  sha256.cuh      хеши (FIPS 180-4)
│   ├── ripemd160.cuh  keccak256.cuh
│   ├── hmac_sha512.cuh             HMAC с предвычислением ключа
│   ├── pbkdf2_sha512.cuh           PBKDF2 (seed), горячая точка
│   ├── bip32.cuh                   master + CKDpriv по путям
│   ├── secp256k1/                  ВЕНДОР (VanitySearch/BitCrack) + glue
│   ├── base58.cuh  bech32.cuh      кодирование адресов
│   ├── address.cuh                 сборка всех адресов + EIP-55
│   └── candidate_kernel.cu         главное ядро (поток = кандидат)
├── src/host/
│   ├── permute.hpp                 генератор кандидатов (чистый C++)
│   ├── host_wordlist.hpp  host_sha256.hpp
│   ├── wordlist_data.h             словарь (автоген из wordlist.txt)
│   ├── device_api.cuh              интерфейс хост↔устройство
│   └── main.cu                     оркестрация, флаги, вывод
├── src/validate/                   кросс-валидация (см. ниже)
├── tools/gen_wordlist.py           генерация wordlist_data.h
├── Makefile  CMakeLists.txt
└── wordlist.txt                    копия BIP39 (идентична monica_rs)
```

## Путь реализации — ПУТЬ B (безопаснее)

EC-математику secp256k1 **не пишем с нуля** — берём обкатанный GPU-кернел из
линейки VanitySearch / BitCrack и подключаем через тонкий контракт
(`src/kernels/secp256k1/VENDOR.md`: нужна одна операция `k·G → (x,y)`). Остальное
(PBKDF2+BIP32-glue, генератор кандидатов, оркестрация, base58/bech32, keccak,
сериализация pubkey) — наше, и именно оно под прицелом кросс-валидации.

## Сборка (на GPU-боксе)

```bash
# 1) вендорный secp256k1 — см. src/kernels/secp256k1/VENDOR.md
#    положить secp256k1_vendor.cu в src/kernels/secp256k1/

# 2) (словарь уже сгенерирован; при обновлении wordlist.txt:)
make wordlist

# 3) сборка
make all                 # monica_gpu + kat + host_selftest
#   либо: mkdir build && cd build && cmake -DCMAKE_CUDA_ARCHITECTURES=89 .. && cmake --build . -j

# 4) ОБЯЗАТЕЛЬНО — валидация (см. src/validate/README.md)
src/validate/kat
src/validate/cross_check.sh ./monica_gpu ../monica_rs/target/release/monica \
    "abandon ability able about above absent absorb abstract absurd abuse access" 0 50
```

`GPU_ARCH`/`CMAKE_CUDA_ARCHITECTURES`: `sm_89`/`89` — RTX 4090 (Ada). Под другую
карту поменять.

## Запуск

Флаги совместимы с CPU-monica — GPU-воркер встаёт в тот же пулл-центр
(`center.py` / `agent.sh`):

```bash
# восстановление своего кошелька (пишет только совпавшие фразы в found.txt)
monica_gpu -words "<11 слов>" -target <your-eth-address>

# шард для распределённого запуска (как на CPU: диапазон по индексу Heap)
monica_gpu -words "<11 слов>" -target <your-eth-address> -from 0 -to 1000000

# полный перебор со всеми адресами (wallets.txt) — для валидации и общего режима
monica_gpu -words "<11 слов>" -full
```

Флаги — 1:1 с CPU-monica (плюс GPU-специфичные):

| Флаг | Смысл |
|------|-------|
| `-words "<11 слов>"` | 11 известных слов; если пусто — спросит в stdin |
| `-target <addr>` | восстановление: писать только совпавшие фразы (found.txt) |
| `-from N` / `-to M` | шард по индексу Heap (raw_idx) — как в CPU |
| `-out <dir>` | каталог результатов (по умолчанию `results`) |
| `-limit N` | лимит перестановок (после дедупа) |
| `-no-eth` | не считать ETH (быстрее; wallets.txt без ETH-поля) |
| `-api <url>` | POST всех адресов куска на API одним запросом (`{"addresses":[...]}`) |
| `-api-token <t>` | Bearer-токен для `-api` |
| `-nice N` | приоритет процесса (Unix) |
| `-workers N` | принимается для совместимости; на GPU не используется |
| `-gpu-batch N` | кандидатов на запуск ядра (GPU-специфично, по умолч. 1<<20) |
| `-tpb N` | потоков на блок (по умолчанию 256) |
| `-device N` | номер CUDA-устройства |
| `-full` | полный перебор со всеми адресами даже без `-target` |

В режиме `-target` сверяется только ETH-адрес (как в CPU-monica), совпадения
пишутся в `<out>/<ts>/found.txt`. Без `-target`: `wallets.txt` всегда,
`addresses.txt` — если не задан `-api`, иначе все адреса куска уходят одним
POST'ом на API (ретраи 3×, фоллбэк в `failed_batches.txt`). `-api` требует
`curl` в PATH.

### Пул / панель center.py

GPU-воркер встаёт в пул как есть: `agent.sh` с `BIN=monica_gpu` шлёт heartbeat
центру (id = hostname), так что машина светится 🟢 в панели. `agent.sh` парсит
скорость из stdout по строке `Средняя скорость: N перест/с`, которую
`monica_gpu` печатает в **перестановках/с** (кандидаты ÷ 128) — число
сопоставимо с CPU-воркерами в общей сумме панели.

## Корректность — первый класс

Полное описание — `src/validate/README.md`. Коротко:

- **Контур 1 (генератор кандидатов)** — уже зелёный на Маке: фразы GPU-хоста
  побайтово = CPU-monica (распределённые слова, срединный шард, дедуп повторов).
- **Контур 2 (примитивы, device KAT)** — SHA-512/Keccak-256/PBKDF2→BIP39-seed/
  secp256k1(1)→G на канонических векторах (`src/validate/vectors.md`).
- **Контур 3 (адреса end-to-end)** — все 4 адреса GPU == CPU на большой выборке.

Пока контуры 2–3 не зелёные на GPU-боксе, GPU-ответ «не найдено» не считается
доказательством отсутствия кошелька.

## Оптимизация (после того, как всё зелёное)

Горячая точка — PBKDF2/SHA-512. Идеи (в порядке отдачи): держать ipad/opad
mid-state в регистрах (уже сделано в `hmac_sha512.cuh`); развернуть раунды
SHA-512; таблица `K` в shared/constant; один поток на кандидата с минимумом
локальной памяти (следить за occupancy и register pressure); батчи под размер
VRAM. Профилировать `nsys`/`ncu`, цель — PBKDF2-bound, не memory-bound.
