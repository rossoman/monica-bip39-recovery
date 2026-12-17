// common.cuh — общие типы, макросы и endian-хелперы для monica_gpu.
//
// Все 256-битные скаляры (приватные ключи, chain code, hash160 и т.п.) храним
// как 8 × uint32 в big-endian «limb order»: w[0] — старшие 32 бита, w[7] — младшие.
// Это совпадает с байтовым порядком сериализации ключей в BIP32/secp256k1,
// что минимизирует перестановки байт в glue-коде.
#pragma once
#include <stdint.h>

#ifdef __CUDACC__
  #define HD __host__ __device__
  #define DEV __device__
  #define HOST __host__
  #define FORCEINLINE __forceinline__
#else
  // Позволяет компилировать/линтить хост-утилиты без nvcc.
  #define HD
  #define DEV
  #define HOST
  #define FORCEINLINE inline
#endif

// 256-битное число как 8 big-endian limb'ов (w[0] = MSW).
typedef struct {
    uint32_t w[8];
} u256;

// ---- endian helpers -------------------------------------------------------

HD FORCEINLINE uint32_t load_be32(const uint8_t* p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  |  (uint32_t)p[3];
}

HD FORCEINLINE void store_be32(uint8_t* p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)(v);
}

HD FORCEINLINE uint64_t load_be64(const uint8_t* p) {
    return ((uint64_t)load_be32(p) << 32) | (uint64_t)load_be32(p + 4);
}

HD FORCEINLINE void store_be64(uint8_t* p, uint64_t v) {
    store_be32(p, (uint32_t)(v >> 32));
    store_be32(p + 4, (uint32_t)(v & 0xffffffffu));
}

HD FORCEINLINE uint32_t rotr32(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }
HD FORCEINLINE uint32_t rotl32(uint32_t x, int n) { return (x << n) | (x >> (32 - n)); }
// На устройстве 64-битная ротация эмулируется; funnel-shift на 32-битных
// половинах короче. Сдвиги в SHA-512 — константы, так что ветки сворачиваются.
HD FORCEINLINE uint64_t rotr64(uint64_t x, int n) {
#ifdef __CUDA_ARCH__
    uint32_t lo = (uint32_t)x, hi = (uint32_t)(x >> 32), rlo, rhi;
    if (n < 32) { rlo = __funnelshift_r(lo, hi, n);     rhi = __funnelshift_r(hi, lo, n); }
    else        { int m = n - 32; rlo = __funnelshift_r(hi, lo, m); rhi = __funnelshift_r(lo, hi, m); }
    return ((uint64_t)rhi << 32) | rlo;
#else
    return (x >> n) | (x << (64 - n));
#endif
}
HD FORCEINLINE uint64_t rotl64(uint64_t x, int n) { return (x << n) | (x >> (64 - n)); }

// u256 <-> 32 big-endian bytes.
HD FORCEINLINE void u256_from_be32(u256* o, const uint8_t b[32]) {
    #pragma unroll
    for (int i = 0; i < 8; i++) o->w[i] = load_be32(b + i * 4);
}
HD FORCEINLINE void u256_to_be32(const u256* a, uint8_t b[32]) {
    #pragma unroll
    for (int i = 0; i < 8; i++) store_be32(b + i * 4, a->w[i]);
}

// Константы адресации и путей деривации (эталон — monica_rs/src/main.rs).
#define ADDR_LEGACY  0   // m/44'/0'/0'/0/0  -> P2PKH   (base58, version 0x00)
#define ADDR_NESTED  1   // m/49'/0'/0'/0/0  -> P2SH-P2WPKH (base58, version 0x05)
#define ADDR_NATIVE  2   // m/84'/0'/0'/0/0  -> P2WPKH  (bech32, hrp "bc", v0)
#define ADDR_ETH     3   // m/44'/60'/0'/0/0 -> Keccak-256 + EIP-55
#define ADDR_COUNT   4

// Hardened bit для индексов BIP32.
#define BIP32_HARDENED 0x80000000u
