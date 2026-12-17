// bip32.cuh — BIP32: master из seed + CKDpriv по путям деривации.
// Эталон: bitcoin::bip32::Xpriv::new_master + derive_priv (monica_rs).
//
// Храним узел как (priv:u256, chaincode[32]). Публичную деривацию (CKDpub) не
// используем — monica деривит приватные пути, затем берёт pubkey на конце.
#pragma once
#include "hmac_sha512.cuh"
#include "secp256k1/secp256k1_device.cuh"

typedef struct {
    u256    priv;          // приватный ключ узла (big-endian limbs)
    uint8_t chaincode[32];
    bool    valid;
} bip32_node;

// master: I = HMAC-SHA512("Bitcoin seed", seed[64]); IL=priv, IR=chaincode.
DEV static void bip32_master(const uint8_t seed[64], bip32_node* out) {
    uint8_t I[64];
    hmac_sha512((const uint8_t*)"Bitcoin seed", 12, seed, 64, I);
    u256_from_be32(&out->priv, I);
    for (int i = 0; i < 32; i++) out->chaincode[i] = I[32 + i];
    // master priv должен быть в (0, n). При сиде из PBKDF2 нарушение ~невозможно,
    // но проверяем честно — тихий пропуск недопустим.
    out->valid = !u256_is_zero(&out->priv) && !u256_ge_n(&out->priv);
}

// Один шаг CKDpriv. index со старшим битом => hardened.
DEV static void bip32_ckd_priv(const bip32_node* parent, uint32_t index, bip32_node* child) {
    if (!parent->valid) { child->valid = false; return; }

    uint8_t data[1 + 32 + 4];   // max: 0x00||ser256(k)||ser32(i)  или serP(point)||ser32(i)
    uint32_t dlen;

    if (index & BIP32_HARDENED) {
        data[0] = 0x00;
        u256_to_be32(&parent->priv, data + 1);
        dlen = 33;
    } else {
        uint8_t comp[33], uncomp[65];
        if (!secp256k1_pubkey_from_priv(&parent->priv, comp, uncomp)) { child->valid = false; return; }
        for (int i = 0; i < 33; i++) data[i] = comp[i];
        dlen = 33;
    }
    store_be32(data + dlen, index);
    dlen += 4;

    uint8_t I[64];
    hmac_sha512(parent->chaincode, 32, data, dlen, I);

    u256 il; u256_from_be32(&il, I);
    // BIP32: если IL >= n — ключ невалиден, этот индекс пропускается.
    if (u256_ge_n(&il)) { child->valid = false; return; }
    u256_add_mod_n(&il, &parent->priv, &child->priv);
    if (u256_is_zero(&child->priv)) { child->valid = false; return; }
    for (int i = 0; i < 32; i++) child->chaincode[i] = I[32 + i];
    child->valid = true;
}

// Деривация полного пути из массива индексов (hardened-биты уже проставлены).
DEV static void bip32_derive_path(const bip32_node* master,
                                  const uint32_t* path, int plen,
                                  bip32_node* out) {
    bip32_node cur = *master;
    for (int i = 0; i < plen; i++) {
        bip32_node nxt;
        bip32_ckd_priv(&cur, path[i], &nxt);
        cur = nxt;
        if (!cur.valid) { out->valid = false; return; }
    }
    *out = cur;
}
