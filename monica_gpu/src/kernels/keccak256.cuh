// keccak256.cuh — Keccak-256 (ОРИГИНАЛЬНЫЙ Keccak, padding 0x01, НЕ SHA3-256 с 0x06).
// Это ровно то, что даёт tiny-keccak::Keccak::v256() в monica_rs — для ETH-адреса
// и EIP-55 checksum. Разница в один бит padding'а тихо ломает адрес => строго 0x01.
#pragma once
#include "../../include/common.cuh"

#define KECCAK256_RATE 136   // байт (1088 бит) для 256-битного варианта

__device__ __constant__ static const uint64_t KECCAK_RC[24] = {
    0x0000000000000001ULL,0x0000000000008082ULL,0x800000000000808aULL,0x8000000080008000ULL,
    0x000000000000808bULL,0x0000000080000001ULL,0x8000000080008081ULL,0x8000000000008009ULL,
    0x000000000000008aULL,0x0000000000000088ULL,0x0000000080008009ULL,0x000000008000000aULL,
    0x000000008000808bULL,0x800000000000008bULL,0x8000000000008089ULL,0x8000000000008003ULL,
    0x8000000000008002ULL,0x8000000000000080ULL,0x000000000000800aULL,0x800000008000000aULL,
    0x8000000080008081ULL,0x8000000000008080ULL,0x0000000080000001ULL,0x8000000080008008ULL
};
__device__ __constant__ static const int KECCAK_ROT[24] = {
    1,3,6,10,15,21,28,36,45,55,2,14,27,41,56,8,25,43,62,18,39,61,20,44
};
__device__ __constant__ static const int KECCAK_PI[24] = {
    10,7,11,17,18,3,5,16,8,21,24,4,15,23,19,13,12,2,20,14,22,9,6,1
};

DEV static void keccak_f(uint64_t s[25]) {
    #pragma unroll 1
    for (int round = 0; round < 24; round++) {
        uint64_t bc[5];
        #pragma unroll
        for (int i = 0; i < 5; i++)
            bc[i] = s[i] ^ s[i+5] ^ s[i+10] ^ s[i+15] ^ s[i+20];
        #pragma unroll
        for (int i = 0; i < 5; i++) {
            uint64_t t = bc[(i+4)%5] ^ rotl64(bc[(i+1)%5], 1);
            for (int j = 0; j < 25; j += 5) s[j+i] ^= t;
        }
        // Rho + Pi
        uint64_t tmp = s[1];
        #pragma unroll
        for (int i = 0; i < 24; i++) {
            int j = KECCAK_PI[i];
            uint64_t t2 = s[j];
            s[j] = rotl64(tmp, KECCAK_ROT[i]);
            tmp = t2;
        }
        // Chi
        #pragma unroll
        for (int j = 0; j < 25; j += 5) {
            uint64_t t0=s[j],t1=s[j+1],t2=s[j+2],t3=s[j+3],t4=s[j+4];
            s[j]   = t0 ^ (~t1 & t2);
            s[j+1] = t1 ^ (~t2 & t3);
            s[j+2] = t2 ^ (~t3 & t4);
            s[j+3] = t3 ^ (~t4 & t0);
            s[j+4] = t4 ^ (~t0 & t1);
        }
        s[0] ^= KECCAK_RC[round];
    }
}

// Keccak-256 для коротких сообщений (len < RATE: хватает одного блока absorb).
// В monica это: pubkey[1..] (64 байта) и lower-hex адреса (40 байт) — оба < 136.
DEV static void keccak256_small(const uint8_t* data, uint32_t len, uint8_t out[32]) {
    uint64_t s[25];
    #pragma unroll
    for (int i = 0; i < 25; i++) s[i] = 0;
    uint8_t block[KECCAK256_RATE];
    for (uint32_t i = 0; i < KECCAK256_RATE; i++) block[i] = 0;
    for (uint32_t i = 0; i < len; i++) block[i] = data[i];
    block[len] ^= 0x01;                       // Keccak padding (НЕ 0x06)
    block[KECCAK256_RATE - 1] ^= 0x80;
    #pragma unroll
    for (int i = 0; i < KECCAK256_RATE / 8; i++) {
        uint64_t lane = 0;
        for (int b = 0; b < 8; b++) lane |= (uint64_t)block[i*8 + b] << (8 * b); // LE lanes
        s[i] ^= lane;
    }
    keccak_f(s);
    #pragma unroll
    for (int i = 0; i < 4; i++)               // 32 байта = 4 lane
        for (int b = 0; b < 8; b++) out[i*8 + b] = (uint8_t)(s[i] >> (8 * b));
}
