<div align="center">

# 🔑 Monica

### Быстрое восстановление BIP39 сид-фразы — перепутан порядок слов или потеряно 12-е слово

[English](README.md) · **Русский**

[![Release](https://img.shields.io/github/v/release/rossoman/monica-bip39-recovery?style=flat-square)](https://github.com/rossoman/monica-bip39-recovery/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/rossoman/monica-bip39-recovery/total?style=flat-square)](https://github.com/rossoman/monica-bip39-recovery/releases)
[![License: MIT](https://img.shields.io/github/license/rossoman/monica-bip39-recovery?style=flat-square)](LICENSE)
[![Stars](https://img.shields.io/github/stars/rossoman/monica-bip39-recovery?style=flat-square)](https://github.com/rossoman/monica-bip39-recovery/stargazers)
<br>
![Rust](https://img.shields.io/badge/Rust-CPU-orange?style=flat-square&logo=rust)
![CUDA](https://img.shields.io/badge/CUDA-GPU-76B900?style=flat-square&logo=nvidia)
![Platforms](https://img.shields.io/badge/Linux%20%7C%20macOS%20%7C%20Windows-lightgrey?style=flat-square)

[**⬇️ Скачать**](https://github.com/rossoman/monica-bip39-recovery/releases/latest) ·
[**🚀 Быстрый старт**](#start) ·
[**❓ Вопросы**](#faq) ·
[**💖 Поддержать**](#donate)

</div>

---

Вы записали сид-фразу из 12 слов, но **порядок перепутался** или **последнее слово потерялось**.
Monica берёт **11 известных слов**, перебирает все перестановки (11! = 39 916 800), к каждой достраивает
все 128 корректных по контрольной сумме 12-х слов и вычисляет адреса — пока не найдёт **ваш** кошелёк.

| | |
|---|---|
| 🔀 **Перебор порядка слов** | все 11! перестановок 11 известных слов |
| 🧩 **Подбор последнего слова** | только 128 слов, проходящих контрольную сумму BIP39 |
| 🪙 **Bitcoin + Ethereum** | Legacy `1…` (BIP44), Nested SegWit `3…` (BIP49), Native SegWit `bc1q…` (BIP84), ETH `0x…` |
| 🎯 **Режим поиска цели** | укажите свой ETH-адрес — Monica оставит только совпавшую фразу |
| ⚡ **Скорость** | многопоточный Rust на CPU, экспериментальная CUDA-сборка для видеокарт NVIDIA |
| 🖥️ **Масштабирование** | раздача диапазонов по своим машинам (`-from/-to`, SSH-кластер, пулл-центр с веб-панелью) |
| 🔒 **Офлайн** | интернет не нужен — слова не покидают ваш компьютер |

> [!IMPORTANT]
> Monica — для восстановления **собственного** кошелька. Запускайте **офлайн** на машинах, которым доверяете.
> Никогда не вводите сид-фразу на сайтах, в ботах и на чужих серверах: у кого фраза — у того и деньги.

<a id="start"></a>

## 🚀 Быстрый старт

**1. Скачайте** бинарь под свою ОС из [Releases](https://github.com/rossoman/monica-bip39-recovery/releases/latest):

| ОС | Файл |
|---|---|
| Linux x86-64 (статический, без зависимостей) | `monica-linux-x86_64` |
| macOS (Intel; на Apple Silicon — через Rosetta 2) | `monica-macos-x86_64` |
| Windows x86-64 | `monica-windows-x86_64.exe` |
| Linux + NVIDIA RTX 40xx (CUDA, sm_89) | `monica_gpu-linux-sm89` |

Сверьте файл с `SHA256SUMS.txt` из того же релиза.

**2. Запустите** с 11 известными словами (в любом порядке) и ETH-адресом своего кошелька:

```bash
chmod +x monica-linux-x86_64
./monica-linux-x86_64 -words "better off alone seven nation army all night long rocket man" \
  -target <your-eth-address>
```

Число потоков и приоритет подбираются автоматически (половина ядер, низкий приоритет) —
бинарь печатает выбор при старте:

```
ℹ️ воркеров: 6 из 12 ядер | nice: 10 | диапазон: [0, ∞)
```

Найденная фраза записывается в `results/<timestamp>/found.txt` — обычно одна, всё остальное
отбрасывается на лету, гигабайты на диске не копятся.

**3. Восстановите** найденную фразу в кошельке: [Sparrow](https://sparrowwallet.com/) или
[Electrum](https://electrum.org/) для биткоина, MetaMask для Ethereum.

## ⚙️ Опции

Все необязательные.

| Флаг | По умолчанию | Описание |
|------|--------------|----------|
| `-words "<11 слов>"` | спросит в stdin | 11 известных слов BIP39 в любом порядке |
| `-target <addr>` | — | восстановление: писать только фразы, совпавшие с ETH-адресом |
| `-out <dir>` | `results` | папка для результатов |
| `-limit <N>` | `0` (все) | ограничить число перестановок |
| `-no-eth` | — | только BTC-адреса (быстрее) |
| `-from <i>` / `-to <j>` | `0` / ∞ | диапазон перестановок `[i, j)` — для разбиения по машинам |
| `-api <url>` | — | слать адреса батчами на свой endpoint вместо записи на диск |
| `-api-token <tok>` | — | Bearer-токен для `-api` |
| `-batch <N>` | `5000` | размер батча для `-api` |
| `-workers <N>` | половина ядер | переопределить число потоков |
| `-nice <N>` | `10` | переопределить приоритет (только Unix) |

Без `-target` Monica пишет всех кандидатов в `results/<timestamp>/`: `wallets.txt`
(`фраза;legacy;nested;native;eth`) и `addresses.txt` (адрес на строку). Полный прогон — это
~5,1 млрд фраз, поэтому, если знаете адрес, используйте `-target`.

С `-api` на диск ничего не пишется: адреса уходят в endpoint батчами (`{"addresses":[...]}`,
заголовок `Authorization: Bearer <token>`). При сбое POST батч дописывается в `failed_batches.txt`.

## 🛠️ Сборка из исходников

Из папки `monica_rs` — скрипт сам поставит Rust (и, если надо, C-компилятор).

```bash
./install.sh            # обычный бинарь под эту машину
./install.sh --static   # Linux: один статический файл, работает на любом Linux x86-64
```

- **macOS** — `./install.sh` поставит Xcode Command Line Tools и Rust, соберёт под архитектуру
  вашего Мака (Apple Silicon `arm64` или Intel `x86_64`). `--static` на macOS не поддерживается.
- **Windows** — проще всего через WSL; нативно: `cargo build --release` → `target\release\monica.exe`
  (флаг `-nice` на Windows игнорируется).
- **GPU (CUDA)** — см. [`monica_gpu/README.md`](monica_gpu/README.md).

## 🖥️ Несколько своих машин

Перебор делится на диапазоны через `-from/-to`. В комплекте два способа раздать его по **своим** машинам.

### SSH-кластер — `cluster.sh`

1. Скопируйте `servers.txt.example` в `servers.txt` и впишите свои машины (`user@host [порт]`).
2. Разложите бинарь: `./provision.sh` копирует статический бинарь и `agent.sh` на все сервера одной командой.
3. Запустите:

```bash
./cluster.sh "better off alone seven nation army all night long rocket man"
```

Каждая машина считает свой кусок и пишет в `~/monica_results`. План без запуска — `DRY_RUN=1 ./cluster.sh "..."`,
прогресс — `ssh <машина> 'tail -f ~/monica_results/run_*.log'`.

### Пулл-центр — `center.py` + `agent.sh`

Центр раздаёт диапазоны, воркеры сами их забирают — SSH не нужен, только бинарь и URL центра.

```bash
# на одной машине — центр (python3, откройте порт)
WORDS="<11 слов>" TOKEN=secret PORT=8080 python3 center.py

# на каждой машине — воркер (бинарь + curl)
CENTER=http://<ip-центра>:8080 TOKEN=secret ./agent.sh
```

Панель — `http://<ip-центра>:8080/`: прогресс, онлайн-воркеры, их скорость, кнопки
**«⏸ Стоп всем»** / **«▶ Продолжить»**. Центр сохраняет позицию в `center_state.txt` и после
перезапуска продолжает. Если воркер умер посреди куска, этот диапазон автоматически не
переназначается — перезапустите воркер или прогоните диапазон вручную через `-from/-to`.

<a id="faq"></a>

## ❓ Вопросы

<details>
<summary><b>Знаю все 12 слов, но не порядок</b></summary>

Передайте любые 11. Monica считает, что неизвестное слово стоит **последним**; если сомнительное
слово на самом деле в середине — запустите по разу для каждого кандидата на «последнее».
</details>

<details>
<summary><b>Поддерживаются фразы из 24 слов?</b></summary>

Нет — только 12 слов (11 известных + последнее). 24! перестановок не переберёт никто.
</details>

<details>
<summary><b>Сколько длится полный перебор?</b></summary>

Всё упирается в PBKDF2-HMAC-SHA512 (2048 итераций на фразу, обязательны по BIP39). Полный прогон —
~5,1 млрд фраз: дни на одном CPU, заметно быстрее на нескольких машинах или GPU.
Смотрите скорость, которую печатает Monica, и умножайте.
</details>

<details>
<summary><b>Помню только биткоин-адрес, а не ETH</b></summary>

`-target` пока сравнивает ETH-адрес (`m/44'/60'/0'/0/0`). Без него Monica пишет все BTC-адреса
в `addresses.txt` — ищите свой адрес в этом файле.
</details>

<details>
<summary><b>У меня был пароль BIP39 (25-е слово)</b></summary>

Пока не поддерживается: сид вычисляется с пустым паролем.
</details>

## 📚 Ссылки

- Стандарты: [BIP39 (мнемоника)](https://github.com/bitcoin/bips/blob/master/bip-0039.mediawiki) ·
  [BIP32 (HD-кошельки)](https://github.com/bitcoin/bips/blob/master/bip-0032.mediawiki) ·
  [BIP44](https://github.com/bitcoin/bips/blob/master/bip-0044.mediawiki) ·
  [BIP49](https://github.com/bitcoin/bips/blob/master/bip-0049.mediawiki) ·
  [BIP84](https://github.com/bitcoin/bips/blob/master/bip-0084.mediawiki)
- [Словарь BIP39 (английский)](https://github.com/bitcoin/bips/blob/master/bip-0039/english.txt)
- Восстановить найденную фразу: [Sparrow Wallet](https://sparrowwallet.com/) · [Electrum](https://electrum.org/)
- Нашли баг или есть идея? [Создайте issue](https://github.com/rossoman/monica-bip39-recovery/issues)

<a id="donate"></a>

## 💖 Поддержать проект

<div align="center">

**Monica вернула вам монеты? Небольшой донат поможет проекту жить.** 🙏

<table>
  <tr>
    <th>₿ Bitcoin</th>
    <th>Ξ Ethereum и EVM</th>
    <th>₮ USDT · Tron</th>
  </tr>
  <tr>
    <td align="center"><img src=".github/assets/qr-btc.svg" width="160" alt="Bitcoin QR"></td>
    <td align="center"><img src=".github/assets/qr-evm.svg" width="160" alt="Ethereum QR"></td>
    <td align="center"><img src=".github/assets/qr-tron.svg" width="160" alt="Tron QR"></td>
  </tr>
  <tr>
    <td align="center"><sub>BTC</sub></td>
    <td align="center"><sub>ETH · USDT · USDC<br>ERC-20 · BEP-20 · Polygon · Arbitrum · Base</sub></td>
    <td align="center"><sub>USDT TRC-20 · TRX</sub></td>
  </tr>
</table>

</div>

```text
BTC          bc1qvlc3kjnrg760qzgsjqxzn23gerrararlq0gtxr
ETH / EVM    0x52ef63516b3a899b1de9ff2d8a01471fbbaf5fc7
USDT TRC-20  TM7LEeLqwnxTh6JjAsSq9Vud16Zbh2geXH
```

> [!WARNING]
> Проверьте сеть перед отправкой: **TRC-20 — только на адрес `T…`**, EVM-токены — только на `0x…`.

⭐ Нет возможности задонатить? **Поставьте звезду** — так Monica проще найти другим.

## 📄 Лицензия

[MIT](LICENSE)
