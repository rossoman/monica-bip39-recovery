// pbkdf2_sha512.cuh — PBKDF2-HMAC-SHA512, dkLen=64, c=2048.
// Эталон: pbkdf2::pbkdf2_hmac::<Sha512>(phrase, b"mnemonic", 2048, &mut seed[64]).
//
// Для BIP39 seed: P = UTF-8 фраза, S = "mnemonic" (БЕЗ passphrase — её нет в monica),
// dkLen=64 = ровно один hLen-блок, значит единственный блок T_1 и конкатенации нет.
// Это ~99% времени всего перебора (2048 * 2 SHA-512 сжатий на кандидата).
//
// Горячий цикл (итерации 2..2048) считает U_j = HMAC(P, U_{j-1}), где сообщение
// ВСЕГДА ровно 64 байта. Поэтому вместо общей машинерии ctx/update/final
// (побайтовое копирование в буфер + добивка padding'а по одному байту) строим
// оба 128-байтных блока прямо как слова w[16] и зовём ядро сжатия дважды.
// Длина сообщения HMAC = 128 (блок ключа, уже в mid-state) + 64 = 192 байта
// = 1536 бит — это и кладём в поле длины.
#pragma once
#include "hmac_sha512.cuh"

#define PBKDF2_SALT_PREFIX_MAX 16   // "mnemonic" = 8 байт; запас

// HMAC-SHA512 для сообщения ровно 64 байта по предвычисленным mid-state'ам.
DEV FORCEINLINE void hmac_sha512_msg64(const uint64_t i_state[8],
                                       const uint64_t o_state[8],
                                       const uint8_t in[64], uint8_t out[64]) {
    uint64_t w[16];
    // --- inner: сообщение = in (64 байта) ---
    #pragma unroll
    for (int k = 0; k < 8; k++) w[k] = load_be64(in + k * 8);
    w[8] = 0x8000000000000000ULL;          // padding 0x80
    #pragma unroll
    for (int k = 9; k < 15; k++) w[k] = 0;
    w[15] = 1536ULL;                        // длина в битах (192 байта)
    uint64_t h[8];
    #pragma unroll
    for (int k = 0; k < 8; k++) h[k] = i_state[k];
    sha512_compress_words(h, w);            // inner digest = h[0..7]

    // --- outer: сообщение = inner digest (64 байта) ---
    uint64_t w2[16];
    #pragma unroll
    for (int k = 0; k < 8; k++) w2[k] = h[k];
    w2[8] = 0x8000000000000000ULL;
    #pragma unroll
    for (int k = 9; k < 15; k++) w2[k] = 0;
    w2[15] = 1536ULL;
    uint64_t ho[8];
    #pragma unroll
    for (int k = 0; k < 8; k++) ho[k] = o_state[k];
    sha512_compress_words(ho, w2);
    #pragma unroll
    for (int k = 0; k < 8; k++) store_be64(out + k * 8, ho[k]);
}

// Вычисляет 64-байтный seed.
//   pass/passlen   — байты фразы
//   salt/saltlen   — "mnemonic" (8 байт); INT(1) дописывается внутри
DEV static void pbkdf2_hmac_sha512_64(const uint8_t* pass, uint32_t passlen,
                                      const uint8_t* salt, uint32_t saltlen,
                                      uint32_t iters, uint8_t out[64]) {
    hmac_sha512_key key;
    hmac_sha512_setkey(&key, pass, passlen);   // ключ HMAC = пароль, фиксирован

    // U_1 = HMAC(P, S || INT_32_BE(1)) — сообщение короткое, через общий путь (раз).
    uint8_t block1[PBKDF2_SALT_PREFIX_MAX + 4];
    for (uint32_t i = 0; i < saltlen; i++) block1[i] = salt[i];
    block1[saltlen+0] = 0; block1[saltlen+1] = 0; block1[saltlen+2] = 0; block1[saltlen+3] = 1;

    uint8_t u[64], t[64];
    hmac_sha512_with(&key, block1, saltlen + 4, u);
    #pragma unroll
    for (int i = 0; i < 64; i++) t[i] = u[i];

    // U_j = HMAC(P, U_{j-1}); T ^= U_j — сообщение всегда 64 байта (спец. путь).
    for (uint32_t j = 1; j < iters; j++) {
        hmac_sha512_msg64(key.i_state, key.o_state, u, u);
        #pragma unroll
        for (int i = 0; i < 64; i++) t[i] ^= u[i];
    }
    for (int i = 0; i < 64; i++) out[i] = t[i];
}
