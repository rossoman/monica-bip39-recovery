// hmac_sha512.cuh — HMAC-SHA512 с предвычислением состояний по ключу.
//
// Для PBKDF2 пароль (BIP39-фраза) фиксирован на все 2048 итераций, поэтому
// внутренний (ipad) и внешний (opad) блоки ключа сжимаются ОДИН раз, а дальше
// переиспользуются — это снимает ~половину SHA-512 сжатий в горячем цикле.
#pragma once
#include "sha512.cuh"

// Предвычисленные mid-state'ы SHA-512 после сжатия ipad-/opad-блока ключа.
typedef struct {
    uint64_t i_state[8];   // H после compress(key^ipad)
    uint64_t o_state[8];   // H после compress(key^opad)
} hmac_sha512_key;

// Готовит ключ: если |key| > 128 — key := SHA512(key). Затем строит ipad/opad.
DEV static void hmac_sha512_setkey(hmac_sha512_key* k, const uint8_t* key, uint32_t keylen) {
    uint8_t kb[SHA512_BLOCK];
    if (keylen > SHA512_BLOCK) {
        uint8_t kh[64]; sha512(key, keylen, kh);
        for (int i = 0; i < 64; i++) kb[i] = kh[i];
        for (int i = 64; i < SHA512_BLOCK; i++) kb[i] = 0;
    } else {
        for (uint32_t i = 0; i < keylen; i++) kb[i] = key[i];
        for (uint32_t i = keylen; i < SHA512_BLOCK; i++) kb[i] = 0;
    }
    uint8_t blk[SHA512_BLOCK];
    for (int i = 0; i < SHA512_BLOCK; i++) blk[i] = kb[i] ^ 0x36;
    sha512_ctx c; sha512_init(&c);
    sha512_compress(c.h, blk);
    for (int i = 0; i < 8; i++) k->i_state[i] = c.h[i];
    for (int i = 0; i < SHA512_BLOCK; i++) blk[i] = kb[i] ^ 0x5c;
    sha512_init(&c);
    sha512_compress(c.h, blk);
    for (int i = 0; i < 8; i++) k->o_state[i] = c.h[i];
}

// HMAC по предвычисленному ключу: out = SHA512(opad_block || SHA512(ipad_block || msg)).
// Блок ключа уже учтён в state'ах, поэтому total начинается со 128 (размер блока ключа).
DEV static void hmac_sha512_with(const hmac_sha512_key* k,
                                 const uint8_t* msg, uint32_t msglen,
                                 uint8_t out[64]) {
    // --- inner ---
    sha512_ctx c;
    for (int i = 0; i < 8; i++) c.h[i] = k->i_state[i];
    c.buflen = 0; c.total = SHA512_BLOCK;      // ключевой блок уже «съеден»
    sha512_update(&c, msg, msglen);
    uint8_t inner[64]; sha512_final(&c, inner);
    // --- outer ---
    for (int i = 0; i < 8; i++) c.h[i] = k->o_state[i];
    c.buflen = 0; c.total = SHA512_BLOCK;
    sha512_update(&c, inner, 64);
    sha512_final(&c, out);
}

// Разовый HMAC-SHA512 (key не предвычислен) — для glue, где ключ меняется.
DEV static void hmac_sha512(const uint8_t* key, uint32_t keylen,
                            const uint8_t* msg, uint32_t msglen, uint8_t out[64]) {
    hmac_sha512_key k; hmac_sha512_setkey(&k, key, keylen);
    hmac_sha512_with(&k, msg, msglen, out);
}
