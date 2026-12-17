// address.cuh — сборка всех адресов из BIP32-мастера.
// Повторяет derive_addresses() из monica_rs/src/main.rs путь-в-путь, байт-в-байт.
#pragma once
#include "bip32.cuh"
#include "sha256.cuh"
#include "ripemd160.cuh"
#include "keccak256.cuh"
#include "base58.cuh"
#include "bech32.cuh"

// hash160 = RIPEMD160(SHA256(data)).
DEV FORCEINLINE void hash160(const uint8_t* data, uint32_t len, uint8_t out[20]) {
    uint8_t sh[32];
    sha256(data, len, sh);
    ripemd160_32(sh, out);
}

// Пути деривации (hardened через | BIP32_HARDENED).
__device__ __constant__ static const uint32_t PATH_LEGACY[5] = {
    44u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u, 0u };
__device__ __constant__ static const uint32_t PATH_NESTED[5] = {
    49u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u, 0u };
__device__ __constant__ static const uint32_t PATH_NATIVE[5] = {
    84u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u, 0u };
__device__ __constant__ static const uint32_t PATH_ETH[5] = {
    44u|BIP32_HARDENED, 60u|BIP32_HARDENED, 0u|BIP32_HARDENED, 0u, 0u };

DEV FORCEINLINE void hex_lower(const uint8_t* b, int n, char* out) {
    const char* H = "0123456789abcdef";
    for (int i = 0; i < n; i++) { out[2*i] = H[b[i]>>4]; out[2*i+1] = H[b[i]&0xf]; }
}

// EIP-55 из 20-байтного адреса -> "0x" + 40 hex (42 символа) + NUL.
DEV static void eth_to_eip55(const uint8_t addr20[20], char out[43]) {
    char lower[40];
    hex_lower(addr20, 20, lower);
    uint8_t kh[32];
    keccak256_small((const uint8_t*)lower, 40, kh);      // keccak256(ascii-hex)
    char khex[64];
    hex_lower(kh, 32, khex);
    out[0] = '0'; out[1] = 'x';
    for (int i = 0; i < 40; i++) {
        char c = lower[i];
        if (c >= '0' && c <= '9') { out[2+i] = c; }
        else {
            // nibble из khex[i]
            char hc = khex[i];
            int nib = (hc <= '9') ? (hc - '0') : (hc - 'a' + 10);
            out[2+i] = (nib >= 8) ? (char)(c - 'a' + 'A') : c;
        }
    }
    out[42] = '\0';
}

// --- адреса из мастера ------------------------------------------------------
// Каждая функция возвращает false, если деривация/pubkey невалидны (их надо
// трактовать как «кандидат пропущен», а НЕ как несовпадение).

DEV static bool addr_legacy(const bip32_node* master, char* out, int cap) {
    bip32_node n; bip32_derive_path(master, PATH_LEGACY, 5, &n);
    if (!n.valid) return false;
    uint8_t comp[33], unc[65];
    if (!secp256k1_pubkey_from_priv(&n.priv, comp, unc)) return false;
    uint8_t h[20]; hash160(comp, 33, h);
    uint8_t payload[21]; payload[0] = 0x00;
    for (int i = 0; i < 20; i++) payload[1+i] = h[i];
    base58check_encode(payload, 21, out, cap);
    return true;
}

DEV static bool addr_nested(const bip32_node* master, char* out, int cap) {
    bip32_node n; bip32_derive_path(master, PATH_NESTED, 5, &n);
    if (!n.valid) return false;
    uint8_t comp[33], unc[65];
    if (!secp256k1_pubkey_from_priv(&n.priv, comp, unc)) return false;
    uint8_t h[20]; hash160(comp, 33, h);
    uint8_t redeem[22]; redeem[0] = 0x00; redeem[1] = 0x14;   // OP_0 PUSH20
    for (int i = 0; i < 20; i++) redeem[2+i] = h[i];
    uint8_t sh[20]; hash160(redeem, 22, sh);
    uint8_t payload[21]; payload[0] = 0x05;                   // mainnet P2SH
    for (int i = 0; i < 20; i++) payload[1+i] = sh[i];
    base58check_encode(payload, 21, out, cap);
    return true;
}

DEV static bool addr_native(const bip32_node* master, char* out, int cap) {
    bip32_node n; bip32_derive_path(master, PATH_NATIVE, 5, &n);
    if (!n.valid) return false;
    uint8_t comp[33], unc[65];
    if (!secp256k1_pubkey_from_priv(&n.priv, comp, unc)) return false;
    uint8_t h[20]; hash160(comp, 33, h);
    bech32_encode_p2wpkh(h, out, cap);
    return true;
}

DEV static bool addr_eth(const bip32_node* master, char* out, int cap) {
    bip32_node n; bip32_derive_path(master, PATH_ETH, 5, &n);
    if (!n.valid) return false;
    uint8_t comp[33], unc[65];
    if (!secp256k1_pubkey_from_priv(&n.priv, comp, unc)) return false;
    uint8_t kh[32];
    keccak256_small(unc + 1, 64, kh);          // keccak256(uncompressed[1..65])
    eth_to_eip55(kh + 12, out);                // младшие 20 байт
    (void)cap;
    return true;
}
