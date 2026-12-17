// base58.cuh — Base58Check-кодирование на устройстве.
// Используется для Legacy (P2PKH, version 0x00) и Nested SegWit (P2SH, version 0x05).
// base58check(payload) = base58( payload || sha256d(payload)[0..4] ).
#pragma once
#include "sha256.cuh"

__device__ __constant__ static const char B58_ALPHABET[59] =
    "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";

// Кодирует data[len] в base58, пишет NUL-терминированную строку в out.
// Полный sweep по буферу (без «high»-оптимизации, чтобы исключить краевой баг).
// Для monica вход <= 25 байт, так что BUF=64 с запасом.
DEV static int base58_encode(const uint8_t* data, int len, char* out, int out_cap) {
    #define B58_BUF 64
    // Ведущие нули -> ведущие '1'.
    int zeros = 0;
    while (zeros < len && data[zeros] == 0) zeros++;

    uint8_t b58[B58_BUF];
    for (int i = 0; i < B58_BUF; i++) b58[i] = 0;

    // Классический алгоритм: big-number деление на 58, младший разряд справа.
    for (int i = zeros; i < len; i++) {
        int carry = data[i];
        for (int j = B58_BUF - 1; j >= 0; j--) {
            carry += 256 * (int)b58[j];
            b58[j] = (uint8_t)(carry % 58);
            carry /= 58;
        }
        // carry обязан обнулиться (B58_BUF достаточно велик для len<=25).
    }

    // Пропускаем ведущие нули в b58.
    int k = 0;
    while (k < B58_BUF && b58[k] == 0) k++;

    int oi = 0;
    for (int i = 0; i < zeros && oi < out_cap - 1; i++) out[oi++] = '1';
    for (; k < B58_BUF && oi < out_cap - 1; k++) out[oi++] = B58_ALPHABET[b58[k]];
    out[oi] = '\0';
    return oi;
    #undef B58_BUF
}

// Base58Check: payload||sha256d(payload)[0..4] -> base58.
// out_cap рекомендуется >= 40.
DEV static int base58check_encode(const uint8_t* payload, int len, char* out, int out_cap) {
    uint8_t full[64];
    for (int i = 0; i < len; i++) full[i] = payload[i];
    uint8_t chk[32];
    sha256d(payload, len, chk);
    for (int i = 0; i < 4; i++) full[len + i] = chk[i];
    return base58_encode(full, len + 4, out, out_cap);
}
