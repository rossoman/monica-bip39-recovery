// bech32.cuh — bech32-кодирование SegWit v0 адреса (P2WPKH), hrp "bc".
// Эталон: bitcoin::Address::p2wpkh (BIP173). Для witness v0 — bech32 (const=1),
// НЕ bech32m. Программа = hash160(pubkey) (20 байт).
#pragma once
#include "../../include/common.cuh"

__device__ __constant__ static const char BECH32_CHARSET[33] =
    "qpzry9x8gf2tvdw0s3jn54khce6mua7l";

DEV FORCEINLINE uint32_t bech32_polymod_step(uint32_t pre, int v) {
    uint32_t b = pre >> 25;
    uint32_t chk = ((pre & 0x1ffffff) << 5) ^ (uint32_t)v;
    if (b & 1)  chk ^= 0x3b6a57b2;
    if (b & 2)  chk ^= 0x26508e6d;
    if (b & 4)  chk ^= 0x1ea119fa;
    if (b & 8)  chk ^= 0x3d4233dd;
    if (b & 16) chk ^= 0x2a1462b3;
    return chk;
}

// Кодирует P2WPKH: hrp "bc" + witver 0 + 5-битная программа + checksum.
// prog = hash160 (20 байт). Пишет NUL-строку в out (нужно >= 43 байта).
DEV static int bech32_encode_p2wpkh(const uint8_t prog[20], char* out, int out_cap) {
    // 1) convertbits 8->5 для 20 байт = 160 бит = 32 пятибитных группы (ровно, pad не нужен,
    //    но BIP173 требует pad=true; 160%5==0 => паддинг не добавляет групп).
    uint8_t five[64];
    int nfive = 0;
    uint32_t acc = 0; int bits = 0;
    for (int i = 0; i < 20; i++) {
        acc = (acc << 8) | prog[i];
        bits += 8;
        while (bits >= 5) {
            bits -= 5;
            five[nfive++] = (uint8_t)((acc >> bits) & 0x1f);
        }
    }
    if (bits > 0) five[nfive++] = (uint8_t)((acc << (5 - bits)) & 0x1f); // для 160 бит не сработает

    // 2) data = [witver=0] + five
    uint8_t data[64];
    int ndata = 0;
    data[ndata++] = 0;                       // witness version 0
    for (int i = 0; i < nfive; i++) data[ndata++] = five[i];

    // 3) checksum: polymod( hrp_expand("bc") + data + [0,0,0,0,0,0] ) ^ 1
    uint32_t chk = 1;
    // hrp "bc": expand = high bits, 0, low bits
    const char hrp[2] = {'b','c'};
    for (int i = 0; i < 2; i++) chk = bech32_polymod_step(chk, hrp[i] >> 5);
    chk = bech32_polymod_step(chk, 0);
    for (int i = 0; i < 2; i++) chk = bech32_polymod_step(chk, hrp[i] & 0x1f);
    for (int i = 0; i < ndata; i++) chk = bech32_polymod_step(chk, data[i]);
    for (int i = 0; i < 6; i++) chk = bech32_polymod_step(chk, 0);
    chk ^= 1;                                // bech32 (v0), для bech32m было бы 0x2bc830a3

    // 4) собрать строку
    int oi = 0;
    out[oi++] = 'b'; out[oi++] = 'c'; out[oi++] = '1';
    for (int i = 0; i < ndata && oi < out_cap - 1; i++) out[oi++] = BECH32_CHARSET[data[i]];
    for (int i = 0; i < 6 && oi < out_cap - 1; i++)
        out[oi++] = BECH32_CHARSET[(chk >> (5 * (5 - i))) & 0x1f];
    out[oi] = '\0';
    return oi;
}
