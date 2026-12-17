// secp256k1_device.cuh — тонкая обёртка над ВЕНДОРНЫМ GPU-кернелом secp256k1.
//
// ПУТЬ B: саму эллиптическую математику (поле Fp, сложение/удвоение точек,
// scalar-mult генератора) НЕ пишем с нуля — она берётся из обкатанной линейки
// VanitySearch / BitCrack. См. VENDOR.md: какие файлы скопировать и какой
// контракт реализовать. Здесь — только glue: вызов вендорного scalar-mult и
// СЕРИАЛИЗАЦИЯ pubkey (байт-порядок!), плюс модулярная арифметика скаляра для BIP32.
//
// Контракт вендора (объявлен ниже как extern "C" __device__):
//   vendor_secp256k1_pubkey(const uint8_t priv_be[32], uint8_t x_be[32], uint8_t y_be[32])
//     -> вычисляет (x,y) = priv * G в аффинных координатах.
//        Вход priv — 32 байта big-endian (как ser256). Выход x,y — 32 байта big-endian.
//        Возвращает false только при priv==0 или priv>=n (точка на бесконечности).
//   Эту функцию реализует вендорный модуль (secp256k1_vendor.cu), а не этот файл.
#pragma once
#include "../../../include/common.cuh"

// Группа secp256k1: порядок n (big-endian limbs, w[0]=MSW).
__device__ __constant__ static const uint32_t SECP256K1_N[8] = {
    0xFFFFFFFFu,0xFFFFFFFFu,0xFFFFFFFFu,0xFFFFFFFEu,
    0xBAAEDCE6u,0xAF48A03Bu,0xBFD25E8Cu,0xD0364141u
};

// ---- вендорный примитив (реализуется при сборке на GPU-боксе) -------------
// На Маке без nvcc этот символ не линкуется — и не должен: компиляция будет на GPU.
extern "C" DEV bool vendor_secp256k1_pubkey(const uint8_t priv_be[32],
                                            uint8_t x_be[32], uint8_t y_be[32]);

// ---- сериализация pubkey (НАШ glue, критичный к байт-порядку) --------------

// Compressed SEC1: 0x02/0x03 || X(32), префикс по чётности Y.
DEV FORCEINLINE void secp256k1_serialize_compressed(const uint8_t x_be[32],
                                                    const uint8_t y_be[32],
                                                    uint8_t out33[33]) {
    out33[0] = (y_be[31] & 1) ? 0x03 : 0x02;   // младший бит Y = последний байт big-endian
    for (int i = 0; i < 32; i++) out33[1 + i] = x_be[i];
}

// Uncompressed SEC1: 0x04 || X(32) || Y(32).
DEV FORCEINLINE void secp256k1_serialize_uncompressed(const uint8_t x_be[32],
                                                      const uint8_t y_be[32],
                                                      uint8_t out65[65]) {
    out65[0] = 0x04;
    for (int i = 0; i < 32; i++) { out65[1 + i] = x_be[i]; out65[33 + i] = y_be[i]; }
}

// pubkey из приватного ключа (u256 big-endian). Возвращает обе формы.
DEV FORCEINLINE bool secp256k1_pubkey_from_priv(const u256* priv,
                                                uint8_t comp33[33],
                                                uint8_t uncomp65[65]) {
    uint8_t pb[32], x[32], y[32];
    u256_to_be32(priv, pb);
    if (!vendor_secp256k1_pubkey(pb, x, y)) return false;
    secp256k1_serialize_compressed(x, y, comp33);
    secp256k1_serialize_uncompressed(x, y, uncomp65);
    return true;
}

// ---- модулярная арифметика скаляра для BIP32 CKDpriv ----------------------
// child = (IL + kpar) mod n. IL и kpar < n (проверки — в вызывающем коде bip32).
// Это целочисленная арифметика (НЕ EC-кривая): пишем сами, но ОБЯЗАТЕЛЬНО
// кросс-валидируем (краевой перенос, редукция ровно на одно n).

// Сравнение a с n: возвращает true если a >= n.
DEV FORCEINLINE bool u256_ge_n(const u256* a) {
    #pragma unroll
    for (int i = 0; i < 8; i++) {
        if (a->w[i] < SECP256K1_N[i]) return false;
        if (a->w[i] > SECP256K1_N[i]) return true;
    }
    return true; // равно n
}

// a == 0 ?
DEV FORCEINLINE bool u256_is_zero(const u256* a) {
    uint32_t acc = 0;
    #pragma unroll
    for (int i = 0; i < 8; i++) acc |= a->w[i];
    return acc == 0;
}

// out = (a + b) mod n. a,b предполагаются < n. Возвращает перенос-флаг использования.
DEV FORCEINLINE void u256_add_mod_n(const u256* a, const u256* b, u256* out) {
    uint64_t carry = 0;
    uint32_t sum[8];
    #pragma unroll
    for (int i = 7; i >= 0; i--) {                 // от младшего limb'а (w[7]) к старшему
        uint64_t s = (uint64_t)a->w[i] + b->w[i] + carry;
        sum[i] = (uint32_t)s;
        carry = s >> 32;
    }
    // Если был перенос за 256 бит ИЛИ sum >= n — вычитаем n.
    u256 tmp; for (int i = 0; i < 8; i++) tmp.w[i] = sum[i];
    bool need_sub = (carry != 0) || u256_ge_n(&tmp);
    if (need_sub) {
        int64_t borrow = 0;
        #pragma unroll
        for (int i = 7; i >= 0; i--) {
            int64_t d = (int64_t)sum[i] - SECP256K1_N[i] - borrow;
            if (d < 0) { d += (1LL << 32); borrow = 1; } else borrow = 0;
            out->w[i] = (uint32_t)d;
        }
    } else {
        for (int i = 0; i < 8; i++) out->w[i] = sum[i];
    }
}
