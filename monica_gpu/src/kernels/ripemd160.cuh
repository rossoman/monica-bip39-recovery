// ripemd160.cuh — RIPEMD-160 на устройстве.
// hash160(x) = RIPEMD160(SHA256(x)) — отпечаток pubkey для всех BTC-адресов.
// Вход у нас всегда 32 байта (дайджест SHA-256) — один блок с padding.
#pragma once
#include "../../include/common.cuh"

#define RIPEMD160_DIGEST 20

// little-endian загрузка (RIPEMD-160 работает с LE словами).
HD FORCEINLINE uint32_t load_le32(const uint8_t* p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
HD FORCEINLINE void store_le32(uint8_t* p, uint32_t v) {
    p[0]=(uint8_t)v; p[1]=(uint8_t)(v>>8); p[2]=(uint8_t)(v>>16); p[3]=(uint8_t)(v>>24);
}

DEV static void ripemd160_compress(uint32_t h[5], const uint8_t block[64]) {
    uint32_t X[16];
    #pragma unroll
    for (int i = 0; i < 16; i++) X[i] = load_le32(block + i * 4);

    auto f1 = [](uint32_t x,uint32_t y,uint32_t z){ return x ^ y ^ z; };
    auto f2 = [](uint32_t x,uint32_t y,uint32_t z){ return (x & y) | (~x & z); };
    auto f3 = [](uint32_t x,uint32_t y,uint32_t z){ return (x | ~y) ^ z; };
    auto f4 = [](uint32_t x,uint32_t y,uint32_t z){ return (x & z) | (y & ~z); };
    auto f5 = [](uint32_t x,uint32_t y,uint32_t z){ return x ^ (y | ~z); };

    // индексы сообщения и величины сдвигов (левая и правая линии)
    static const int rl[80] = {
        0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,
        7,4,13,1,10,6,15,3,12,0,9,5,2,14,11,8,
        3,10,14,4,9,15,8,1,2,7,0,6,13,11,5,12,
        1,9,11,10,0,8,12,4,13,3,7,15,14,5,6,2,
        4,0,5,9,7,12,2,10,14,1,3,8,11,6,15,13 };
    static const int rr[80] = {
        5,14,7,0,9,2,11,4,13,6,15,8,1,10,3,12,
        6,11,3,7,0,13,5,10,14,15,8,12,4,9,1,2,
        15,5,1,3,7,14,6,9,11,8,12,2,10,0,4,13,
        8,6,4,1,3,11,15,0,5,12,2,13,9,7,10,14,
        12,15,10,4,1,5,8,7,6,2,13,14,0,3,9,11 };
    static const int sl[80] = {
        11,14,15,12,5,8,7,9,11,13,14,15,6,7,9,8,
        7,6,8,13,11,9,7,15,7,12,15,9,11,7,13,12,
        11,13,6,7,14,9,13,15,14,8,13,6,5,12,7,5,
        11,12,14,15,14,15,9,8,9,14,5,6,8,6,5,12,
        9,15,5,11,6,8,13,12,5,12,13,14,11,8,5,6 };
    static const int sr[80] = {
        8,9,9,11,13,15,15,5,7,7,8,11,14,14,12,6,
        9,13,15,7,12,8,9,11,7,7,12,7,6,15,13,11,
        9,7,15,11,8,6,6,14,12,13,5,14,13,13,7,5,
        15,5,8,11,14,14,6,14,6,9,12,9,12,5,15,8,
        8,5,12,9,12,5,14,6,8,13,6,5,15,13,11,11 };
    static const uint32_t KL[5] = {0x00000000,0x5a827999,0x6ed9eba1,0x8f1bbcdc,0xa953fd4e};
    static const uint32_t KR[5] = {0x50a28be6,0x5c4dd124,0x6d703ef3,0x7a6d76e9,0x00000000};

    uint32_t al=h[0],bl=h[1],cl=h[2],dl=h[3],el=h[4];
    uint32_t ar=h[0],br=h[1],cr=h[2],dr=h[3],er=h[4];

    #pragma unroll
    for (int j = 0; j < 80; j++) {
        int round = j / 16;
        uint32_t fl, fr;
        switch (round) {
            case 0: fl=f1(bl,cl,dl); fr=f5(br,cr,dr); break;
            case 1: fl=f2(bl,cl,dl); fr=f4(br,cr,dr); break;
            case 2: fl=f3(bl,cl,dl); fr=f3(br,cr,dr); break;
            case 3: fl=f4(bl,cl,dl); fr=f2(br,cr,dr); break;
            default:fl=f5(bl,cl,dl); fr=f1(br,cr,dr); break;
        }
        uint32_t t = rotl32(al + fl + X[rl[j]] + KL[round], sl[j]) + el;
        al=el; el=dl; dl=rotl32(cl,10); cl=bl; bl=t;
        t = rotl32(ar + fr + X[rr[j]] + KR[round], sr[j]) + er;
        ar=er; er=dr; dr=rotl32(cr,10); cr=br; br=t;
    }
    uint32_t tt = h[1] + cl + dr;
    h[1] = h[2] + dl + er;
    h[2] = h[3] + el + ar;
    h[3] = h[4] + al + br;
    h[4] = h[0] + bl + cr;
    h[0] = tt;
}

// RIPEMD-160 для входа длиной 32 байта (один блок + padding).
DEV static void ripemd160_32(const uint8_t in[32], uint8_t out[20]) {
    uint32_t h[5] = {0x67452301,0xefcdab89,0x98badcfe,0x10325476,0xc3d2e1f0};
    uint8_t block[64];
    for (int i = 0; i < 32; i++) block[i] = in[i];
    block[32] = 0x80;
    for (int i = 33; i < 56; i++) block[i] = 0;
    uint64_t bitlen = 32ULL * 8ULL;
    store_le32(block + 56, (uint32_t)(bitlen & 0xffffffffu));
    store_le32(block + 60, (uint32_t)(bitlen >> 32));
    ripemd160_compress(h, block);
    #pragma unroll
    for (int i = 0; i < 5; i++) store_le32(out + i * 4, h[i]);
}
