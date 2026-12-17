# Monica — BIP39 seed phrase recovery (Rust + CUDA GPU)

**Monica** is a fast **BIP39 mnemonic recovery tool**. If you know the words of
your 12-word seed phrase but **lost their order** or the **last (12th) word**,
Monica brute-forces all permutations of 11 known words (11! = 39,916,800),
completes every valid 12th word by the BIP39 checksum (128 candidates), and
derives **Bitcoin** (Legacy P2PKH, Nested SegWit P2SH-P2WPKH, Native SegWit
bech32) and **Ethereum** addresses via BIP32 / BIP44 / BIP49 / BIP84.

- ⚡ Multi-threaded **Rust** CPU version and **CUDA GPU** version (PBKDF2-SHA512, secp256k1, keccak on GPU)
- 🎯 `-target <address>` — stop at the phrase that matches your own wallet address
- 🖥️ Split the search across your own machines (`-from/-to`, `cluster.sh`, pull-center `center.py`)
- 📦 Prebuilt binaries for Linux / macOS / Windows in [Releases](../../releases/latest)

Keywords: bip39, bip32, bip44, mnemonic, seed phrase, recovery seed, lost seed words,
wrong word order, missing word, wallet recovery, bitcoin, ethereum, btcrecover alternative.

### Quick start

```bash
./monica -words "eleven known words of your seed phrase in any order go here" \
  -target <your-eth-address>
```

> ⚠️ For recovering **your own** wallet only. Run it offline on machines you trust —
> never paste your seed words into online services or other people's servers.

## Donate

If Monica helped you get your coins back, consider supporting the project:

| Coin | Address |
|------|---------|
| BTC  | `bc1qvlc3kjnrg760qzgsjqxzn23gerrararlq0gtxr` |
| ETH, USDT / USDC — ERC-20, BEP-20 (BSC), Polygon, Arbitrum, Base | `0x52ef63516b3a899b1de9ff2d8a01471fbbaf5fc7` |
| USDT — TRC-20 (Tron), TRX | `TM7LEeLqwnxTh6JjAsSq9Vud16Zbh2geXH` |

> Please double-check the network: send TRC-20 only to the `T…` address and EVM tokens only to the `0x…` address.

## License

[MIT](LICENSE)

---

# monica (по-русски)


Генератор кошельковых адресов из BIP39-мнемоники. По 11 известным словам
перебирает все перестановки (11! = 39 916 800), для каждой достраивает
корректное 12-е слово по контрольной сумме BIP39 (128 вариантов) и выводит
адреса BTC — Legacy, Nested SegWit, Native SegWit — и ETH.

Назначение — восстановление **собственного** кошелька, когда слова известны,
но утерян их порядок или последнее слово.

## Запуск

```bash
./monica -words "better off alone seven nation army all night long rocket man"
```

Всё. Число потоков и приоритет (`nice`) подбираются **автоматически** —
никаких флагов указывать не нужно. При старте бинарь печатает, что выбрал:

```
ℹ️ воркеров: 6 из 12 ядер | nice: 10 | диапазон: [0, ∞)
```

По умолчанию берётся половина ядер с низким приоритетом — чтобы не мешать
другим задачам на машине.

### Опции (все необязательные)

| Флаг | По умолчанию | Описание |
|------|--------------|----------|
| `-out <dir>` | `results` | папка для результатов (файловый режим) |
| `-limit <N>` | `0` (все) | ограничить число перестановок |
| `-target <addr>` | — | восстановление своего кошелька: писать только фразы, совпавшие с ETH-адресом |
| `-no-eth` | — | только BTC-адреса (без ETH) |
| `-from <i>` / `-to <j>` | `0` / ∞ | диапазон перестановок `[i, j)` — для разбиения по машинам |
| `-api <url>` | — | слать адреса в API батчами, без записи на диск |
| `-api-token <tok>` | — | Bearer-токен для `-api` |
| `-batch <N>` | `5000` | размер батча для `-api` |
| `-workers <N>` | половина ядер | **override** числа потоков (обычно не нужен) |
| `-nice <N>` | `10` | **override** приоритета, Unix-only (обычно не нужен) |

## Готовые бинари

Собранные бинари лежат в [Releases](../../releases/latest) — скачай нужный
в папку `bin/` и запускай, без сборки:

- `monica-linux-x86_64` — статический, для любого Linux x86-64
  (скачал → `chmod +x` → запуск, ничего ставить не нужно)
- `monica-macos-x86_64` — для macOS на Intel (x86-64). На Apple Silicon
  (M1/M2/…) запустится через Rosetta 2; для нативного arm64 собери
  `install.sh` на самом Маке.
- `monica-windows-x86_64.exe` — для Windows x86-64 (просто запустить .exe)
- `monica_gpu-linux-sm89` — GPU-версия (CUDA, RTX 40xx / sm_89), см. `monica_gpu/README.md`

Все CPU-версии собраны из одного кроссплатформенного исходника. Под нативный
Apple Silicon или другую платформу — см. ниже «Сборка под свою ОС».

## Сборка под свою ОС

Из папки `monica_rs`. Скрипт сам поставит Rust (и, если надо, C-компилятор).

### Linux

```bash
./install.sh            # обычный бинарь (зависит от glibc этой машины)
./install.sh --static   # статический: один файл, без зависимостей,
                        # переносится на любой Linux x86-64
```

Статический бинарь удобнее всего: собрал один раз, копируешь на любые свои
Linux-машины, `chmod +x`, запускаешь — ни Rust, ни gcc там не нужны.

### macOS

```bash
./install.sh
```

Поставит Xcode Command Line Tools (если нет) и Rust, соберёт бинарь под
архитектуру твоего Мака (Apple Silicon `arm64` или Intel `x86_64`). Такой
бинарь переносится на другие Маки той же архитектуры. `--static` на macOS
не поддерживается (musl — только Linux).

### Windows

- **WSL** (Linux внутри Windows) — самый простой путь: там работают и
  `install.sh`, и статический Linux-бинарь, без изменений.
- **Нативный `.exe`** — на Windows с установленным Rust:
  ```
  cargo build --release
  ```
  Получится `target\release\monica.exe`. Код кроссплатформенный; флаг `-nice`
  на Windows игнорируется (это Unix-механизм).

## Восстановление своего кошелька (`-target`)

Если известны 11 слов, но потерян их порядок или 12-е слово, а публичный
адрес вы помните — укажите его:

```bash
./monica -words "better off alone seven nation army all night long rocket man" \
  -target <your-eth-address>
```

Генератор сверяет адрес каждой фразы с вашим и пишет в
`results/<timestamp>/found.txt` **только совпавшую** фразу (обычно одну).
Всё остальное отбрасывается на лету — ни `wallets.txt`, ни отправки в API,
ни гигабайтов на диске. Это правильный путь для восстановления: на серверах
не копится ничего, кроме вашей фразы.

## Вывод

Файловый режим создаёт в `results/<timestamp>/`:

- `wallets.txt` — строки `фраза;legacy;nested;native;eth`
- `addresses.txt` — только адреса, по одному на строку

С `-api` ничего на диск не пишется — адреса уходят в указанный endpoint
батчами (`{"addresses":[...]}`, заголовок `Authorization: Bearer <token>`).
При сбое POST батч дописывается в `failed_batches.txt`, чтобы не потерять данные.

## Несколько своих машин

Чтобы восстановить свой кошелёк быстрее, можно раздать диапазоны перестановок
по нескольким **своим** машинам. `cluster.sh` делит `11!` на равные куски и
запускает бинарь на каждой через SSH.

1. Скопируй `servers.txt.example` в `servers.txt` и впиши свои машины
   (`user@host [порт]`, по строке на сервер — можно и локальные по LAN).
2. На каждой машине положи бинарь (`./install.sh --static` + копия файла,
   или `provision.sh`).
3. Запусти раздачу:

```bash
./cluster.sh "better off alone seven nation army all night long rocket man"
```

Каждая машина считает свой диапазон и пишет результаты в `~/monica_results`.
Предпросмотр плана без запуска: `DRY_RUN=1 ./cluster.sh "..."`.
Прогресс: `ssh <машина> 'tail -f ~/monica_results/run_*.log'`.

Только для своих машин и своего кошелька — без сторонних участников,
регистрации, выплат и проверки чужих балансов.

## Пулл-центр (онбординг без SSH)

Альтернатива `cluster.sh`: центр раздаёт диапазоны, а воркеры сами их тянут.
Удобно, когда машин много — новую подключаешь без настройки SSH, ей нужен
только бинарь + URL центра (исходящее соединение).

**На одной машине — центр** (`center.py`, нужен python3; открой порт в фаерволе):

```bash
WORDS="better off alone seven nation army all night long rocket man" \
TOKEN=secret PORT=8080 python3 center.py
```

Центр держит курсор по `11!`, выдаёт куски по `/next`, сохраняет позицию в
`center_state.txt` (можно перезапускать — продолжит). `CHUNK` задаёт размер куска.

**Панель** — открой в браузере `http://<ip-центра>:8080/`: прогресс, список
онлайн-воркеров и их скорость, суммарная скорость (обновляется каждые 5с).
JSON того же — на `/status`. Воркеры появляются в панели сами, как только
запущены (шлют heartbeat) — на стороне центра ничего настраивать не надо.

**На каждой своей машине — воркер** (`agent.sh`, нужен бинарь + curl):

```bash
CENTER=http://<ip-центра>:8080 TOKEN=secret ./agent.sh
```

Воркер в цикле берёт у центра кусок, считает, берёт следующий — пока не кончатся.
Результаты пишет в `~/monica_results` (или добавь `EXTRA_ARGS="-api https://твой-endpoint"`).

**Остановка.** Локально воркер глушится `Ctrl+C` в его терминале (или
`pkill -f agent.sh`). Из панели — кнопка **«⏸ Стоп всем»**: все воркеры
перестают брать новые куски (доделывают текущий и ждут), **«▶ Продолжить»**
возобновляет. На другой ОС укажи путь к бинарю через `BIN=...`.

Минимально: если воркер умер посреди куска, этот диапазон не переназначается
автоматически — перезапусти воркер или прогони тот диапазон вручную
(`-from/-to`). Только для своих машин и своего кошелька — без сторонних
участников, выплат и проверки балансов.

## Деплой на свои сервера одной командой

`provision.sh` раскатывает monica на твои сервера **с Мака по SSH** — копирует
готовый статический бинарь (`bin/monica-linux-x86_64`) + `agent.sh`. Не нужен
ни git, ни Rust, ни gcc на серверах — только SSH-доступ.

```bash
./provision.sh                      # все сервера из servers.txt
./provision.sh user@host 10022      # один конкретный сервер
```

Бинарь статический (musl, static-pie) — один файл, работает на любом Linux
x86_64. Если менял код, пересобери его на Linux-машине с musl-tools
(`monica_rs/install.sh --static`) и положи в `bin/monica-linux-x86_64`.


## Производительность

Упирается в PBKDF2-SHA512 (2048 итераций на фразу, обязательны по BIP39) —
один раз на фразу, независимо от числа адресов. Масштабируется числом ядер
и числом машин (`-from/-to`).
