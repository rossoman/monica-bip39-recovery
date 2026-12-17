// sha256.cuh — SHA-256 (FIPS 180-4) на устройстве.
// Нужен для: base58check (двойной SHA-256 контрольной суммы адресов) и
// при желании для сверки 12-го слова на GPU (на хосте это уже делается).
#pragma once
#include "../../include/common.cuh"

#define SHA256_BLOCK  64
#define SHA256_DIGEST 32

__device__ __constant__ static const uint32_t SHA256_K[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};

typedef struct {
    uint32_t h[8];
    uint8_t  buf[SHA256_BLOCK];
    uint32_t buflen;
    uint64_t total;
} sha256_ctx;

DEV FORCEINLINE void sha256_init(sha256_ctx* c) {
    c->h[0]=0x6a09e667; c->h[1]=0xbb67ae85; c->h[2]=0x3c6ef372; c->h[3]=0xa54ff53a;
    c->h[4]=0x510e527f; c->h[5]=0x9b05688c; c->h[6]=0x1f83d9ab; c->h[7]=0x5be0cd19;
    c->buflen=0; c->total=0;
}

DEV static void sha256_compress(uint32_t h[8], const uint8_t block[64]) {
    uint32_t w[64];
    #pragma unroll
    for (int i = 0; i < 16; i++) w[i] = load_be32(block + i * 4);
    #pragma unroll
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = rotr32(w[i-15],7) ^ rotr32(w[i-15],18) ^ (w[i-15] >> 3);
        uint32_t s1 = rotr32(w[i-2],17) ^ rotr32(w[i-2],19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint32_t a=h[0],b=h[1],cc=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
    #pragma unroll
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = rotr32(e,6) ^ rotr32(e,11) ^ rotr32(e,25);
        uint32_t ch = (e & f) ^ (~e & g);
        uint32_t t1 = hh + S1 + ch + SHA256_K[i] + w[i];
        uint32_t S0 = rotr32(a,2) ^ rotr32(a,13) ^ rotr32(a,22);
        uint32_t maj = (a & b) ^ (a & cc) ^ (b & cc);
        uint32_t t2 = S0 + maj;
        hh=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
    }
    h[0]+=a; h[1]+=b; h[2]+=cc; h[3]+=d; h[4]+=e; h[5]+=f; h[6]+=g; h[7]+=hh;
}

DEV static void sha256_update(sha256_ctx* c, const uint8_t* data, uint32_t len) {
    c->total += len;
    while (len > 0) {
        uint32_t take = SHA256_BLOCK - c->buflen;
        if (take > len) take = len;
        for (uint32_t i = 0; i < take; i++) c->buf[c->buflen + i] = data[i];
        c->buflen += take; data += take; len -= take;
        if (c->buflen == SHA256_BLOCK) { sha256_compress(c->h, c->buf); c->buflen = 0; }
    }
}

DEV static void sha256_final(sha256_ctx* c, uint8_t out[32]) {
    uint64_t bitlen = c->total * 8ULL;
    uint8_t pad = 0x80; sha256_update(c, &pad, 1);
    uint8_t zero = 0x00;
    while (c->buflen != 56) sha256_update(c, &zero, 1);
    uint8_t lenblk[8]; store_be64(lenblk, bitlen);
    sha256_update(c, lenblk, 8);
    #pragma unroll
    for (int i = 0; i < 8; i++) store_be32(out + i * 4, c->h[i]);
}

DEV FORCEINLINE void sha256(const uint8_t* data, uint32_t len, uint8_t out[32]) {
    sha256_ctx c; sha256_init(&c); sha256_update(&c, data, len); sha256_final(&c, out);
}

// double-SHA256, как в base58check.
DEV FORCEINLINE void sha256d(const uint8_t* data, uint32_t len, uint8_t out[32]) {
    uint8_t t[32]; sha256(data, len, t); sha256(t, 32, out);
}
