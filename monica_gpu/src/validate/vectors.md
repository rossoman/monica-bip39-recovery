# Независимые тест-векторы (второй контур защиты)

Помимо кросс-чека с CPU-monica (эталон), держим независимые канонические
векторы BIP39/BIP32. Если GPU совпадает с CPU, но расходится с этой таблицей —
подозрение в первую очередь на таблицу (сверить с источником), затем на обе
реализации сразу.

## Примитивы (проверяются в `kat_device.cu`, автоматически)

| Что | Вход | Ожидаемое |
|-----|------|-----------|
| SHA-512 | `"abc"` | `ddaf35a193617aba…fa54ca49f` (FIPS 180-4) |
| Keccac-256 | `""` (пусто) | `c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470` |
| PBKDF2-HMAC-SHA512 | mnemonic ниже, salt `"mnemonic"`, 2048 | seed ниже |
| secp256k1 | privkey = 1 | `02 79BE667E…16F81798` (точка G) |

## Эталонный мнемоник (Trezor BIP39 test vector)

```
abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about
```

BIP39 seed (passphrase пустая, т.е. salt = `"mnemonic"`):

```
5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc1
9a5ac40b389cd370d086206dec8aa6c43daea6690f20ad3d8d48b2d2ce9e38e4
```

## Адреса для эталонного мнемоника (пути monica)

Источник — iancoleman.io/bip39 (offline). Проверять на GPU-боксе; при
расхождении GPU↔CPU именно эти значения помогают локализовать баг по пути.

| Путь | Тип | Адрес |
|------|-----|-------|
| `m/44'/0'/0'/0/0`  | Legacy P2PKH        | `1LqBGSKuaMjfMPsZVLTdDNqoBgSGuD4gKR` |
| `m/49'/0'/0'/0/0`  | Nested SegWit P2SH  | `37VucYSaXLCAsxYyAPfbSi9eh4iEcbShgf` |
| `m/84'/0'/0'/0/0`  | Native SegWit bech32| `bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu` |
| `m/44'/60'/0'/0/0` | ETH (EIP-55)        | `0x9858EfFD232B4033E47d90003D41EC34EcaEda94` |

Как прогнать этот вектор через GPU после сборки на боксе:
`monica_gpu -words "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon" -to 1 -full`
НО: у этого мнемоника 12-е слово фиксировано (`about`), а monica перебирает
128 вариантов 12-го слова для первых 11. Поэтому для прямой проверки этого
вектора удобнее временный standalone-харнесс «фраза → адреса» (TODO на боксе,
тривиально: взять build_phrase + monica_kernel MODE_FULL на одну фразу), либо
убедиться, что нужная фраза попадает в один из 128 кандидатов первой
перестановки.
