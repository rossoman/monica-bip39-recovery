<div align="center">

# 🔑 Monica

### Fast BIP39 seed phrase recovery — lost word order & missing 12th word

**English** · [Русский](README.ru.md)

[![Release](https://img.shields.io/github/v/release/rossoman/monica-bip39-recovery?style=flat-square)](https://github.com/rossoman/monica-bip39-recovery/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/rossoman/monica-bip39-recovery/total?style=flat-square)](https://github.com/rossoman/monica-bip39-recovery/releases)
[![License: MIT](https://img.shields.io/github/license/rossoman/monica-bip39-recovery?style=flat-square)](LICENSE)
[![Stars](https://img.shields.io/github/stars/rossoman/monica-bip39-recovery?style=flat-square)](https://github.com/rossoman/monica-bip39-recovery/stargazers)
<br>
![Rust](https://img.shields.io/badge/Rust-CPU-orange?style=flat-square&logo=rust)
![CUDA](https://img.shields.io/badge/CUDA-GPU-76B900?style=flat-square&logo=nvidia)
![Platforms](https://img.shields.io/badge/Linux%20%7C%20macOS%20%7C%20Windows-lightgrey?style=flat-square)

[**⬇️ Download**](https://github.com/rossoman/monica-bip39-recovery/releases/latest) ·
[**🚀 Quick start**](#start) ·
[**❓ FAQ**](#faq) ·
[**💖 Donate**](#donate)

</div>

---

You wrote down your 12-word seed phrase, but the **order got mixed up** or the **last word is lost**.
Monica takes the **11 words you know**, tries every permutation (11! = 39,916,800), completes each
with all 128 checksum-valid 12th words, and derives the wallet addresses — until it finds **your** wallet.

| | |
|---|---|
| 🔀 **Brute-forces word order** | all 11! permutations of your 11 known words |
| 🧩 **Finds the missing last word** | only the 128 words that pass the BIP39 checksum |
| 🪙 **Bitcoin + Ethereum** | Legacy `1…` (BIP44), Nested SegWit `3…` (BIP49), Native SegWit `bc1q…` (BIP84), ETH `0x…` |
| 🎯 **Target mode** | give your ETH address — Monica keeps only the matching phrase |
| ⚡ **Fast** | multi-threaded Rust on CPU, experimental CUDA build for NVIDIA GPUs |
| 🖥️ **Scales out** | split the search across your own machines (`-from/-to`, SSH cluster, pull-center with web panel) |
| 🔒 **Offline** | no network needed — your words never leave your machine |

> [!IMPORTANT]
> Monica is for recovering **your own** wallet. Run it **offline** on machines you trust.
> Never paste seed words into websites, bots or other people's servers — anyone with the phrase owns the coins.

<a id="start"></a>

## 🚀 Quick start

**1. Download** the binary for your OS from [Releases](https://github.com/rossoman/monica-bip39-recovery/releases/latest):

| OS | File |
|---|---|
| Linux x86-64 (static, no dependencies) | `monica-linux-x86_64` |
| macOS (Intel; Apple Silicon via Rosetta 2) | `monica-macos-x86_64` |
| Windows x86-64 | `monica-windows-x86_64.exe` |
| Linux + NVIDIA RTX 40xx (CUDA, sm_89) | `monica_gpu-linux-sm89` |

Verify it against `SHA256SUMS.txt` from the same release.

**2. Run** with your 11 known words (any order) and the ETH address of your wallet:

```bash
chmod +x monica-linux-x86_64
./monica-linux-x86_64 -words "better off alone seven nation army all night long rocket man" \
  -target <your-eth-address>
```

Threads and CPU priority are picked automatically (half of the cores, low priority).
The matching phrase is written to `results/<timestamp>/found.txt`.

**3. Restore** the found phrase in a wallet such as [Sparrow](https://sparrowwallet.com/) or
[Electrum](https://electrum.org/) (Bitcoin) or MetaMask (Ethereum).

> [!NOTE]
> The command-line messages are currently in Russian; flags and output files are the same in every language.

## ⚙️ Options

| Flag | Default | Description |
|------|---------|-------------|
| `-words "<11 words>"` | asks on stdin | the 11 known BIP39 words, any order |
| `-target <addr>` | — | recovery mode: keep only phrases whose ETH address matches |
| `-out <dir>` | `results` | output folder |
| `-limit <N>` | `0` (all) | stop after N permutations |
| `-no-eth` | — | Bitcoin addresses only (faster) |
| `-from <i>` / `-to <j>` | `0` / ∞ | permutation range `[i, j)` — to split work between machines |
| `-api <url>` | — | POST addresses to your own endpoint in batches instead of writing to disk |
| `-api-token <tok>` | — | Bearer token for `-api` |
| `-batch <N>` | `5000` | batch size for `-api` |
| `-workers <N>` | half of cores | override thread count |
| `-nice <N>` | `10` | override process priority (Unix only) |

Without `-target`, Monica writes every candidate to `results/<timestamp>/`:
`wallets.txt` (`phrase;legacy;nested;native;eth`) and `addresses.txt` (one address per line).
That's ~5.1 billion phrases for a full run, so use `-target` whenever you know an address.

## 🛠️ Build from source

```bash
cd monica_rs
./install.sh            # installs Rust if needed and builds for this machine
./install.sh --static   # Linux: one static binary that runs on any x86-64 Linux
```

Windows: `cargo build --release` (or just use WSL). GPU build: see [`monica_gpu/README.md`](monica_gpu/README.md).

## 🖥️ Using several machines

The search space can be split into ranges with `-from/-to`. Two helpers are included:

- **`cluster.sh`** — splits 11! evenly and starts Monica on each of your servers over SSH
  (list them in `servers.txt`, see `servers.txt.example`). `DRY_RUN=1` shows the plan.
- **`center.py` + `agent.sh`** — a pull-center: workers ask the center for the next chunk, no SSH needed.
  The center has a web panel with progress, online workers, speed and a pause button.

```bash
# on one machine
WORDS="<11 words>" TOKEN=secret PORT=8080 python3 center.py
# on every worker
CENTER=http://<center-ip>:8080 TOKEN=secret ./agent.sh
```

`provision.sh` copies the static binary and `agent.sh` to all your servers in one command.

<a id="faq"></a>

## ❓ FAQ

<details>
<summary><b>I know all 12 words but not their order</b></summary>

Pass any 11 of them. Monica assumes the unknown word is the **last** one, so if your missing
or doubtful word is actually somewhere in the middle, run it once per candidate "last" word.
</details>

<details>
<summary><b>Does it support 24-word phrases?</b></summary>

No — exactly 12-word phrases (11 known words + the last one). 24! permutations are far beyond any brute force.
</details>

<details>
<summary><b>How long does a full run take?</b></summary>

The bottleneck is PBKDF2-HMAC-SHA512 (2048 iterations per phrase, required by BIP39).
A full run is ~5.1 billion phrases: days on a single CPU, much less on several machines or a GPU.
Watch the speed line Monica prints and multiply.
</details>

<details>
<summary><b>I only remember my Bitcoin address, not ETH</b></summary>

`-target` currently compares the ETH address (`m/44'/60'/0'/0/0`). Without it, Monica writes all
Bitcoin addresses to `addresses.txt`, and you can search that file for your address.
</details>

<details>
<summary><b>I had a BIP39 passphrase (25th word)</b></summary>

Not supported yet: Monica derives seeds with an empty passphrase.
</details>

## 📚 Links

- BIP standards: [BIP39 (mnemonic)](https://github.com/bitcoin/bips/blob/master/bip-0039.mediawiki) ·
  [BIP32 (HD wallets)](https://github.com/bitcoin/bips/blob/master/bip-0032.mediawiki) ·
  [BIP44](https://github.com/bitcoin/bips/blob/master/bip-0044.mediawiki) ·
  [BIP49](https://github.com/bitcoin/bips/blob/master/bip-0049.mediawiki) ·
  [BIP84](https://github.com/bitcoin/bips/blob/master/bip-0084.mediawiki)
- [BIP39 English word list](https://github.com/bitcoin/bips/blob/master/bip-0039/english.txt)
- Restore a found phrase: [Sparrow Wallet](https://sparrowwallet.com/) · [Electrum](https://electrum.org/)
- Found a bug or have an idea? [Open an issue](https://github.com/rossoman/monica-bip39-recovery/issues)

<a id="donate"></a>

## 💖 Donate

<div align="center">

**Monica got your coins back? A small tip keeps the project alive.** 🙏

<table>
  <tr>
    <th>₿ Bitcoin</th>
    <th>Ξ Ethereum & EVM</th>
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
> Check the network before sending: **TRC-20 only to the `T…` address**, EVM tokens only to the `0x…` address.

⭐ Can't donate? **Star the repo** — it helps other people find Monica.

## 📄 License

[MIT](LICENSE)
