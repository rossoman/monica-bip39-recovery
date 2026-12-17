// candidate_kernel.cu — главный GPU-пайплайн: один поток = один кандидат (12 слов).
//
// Поток: индексы слов -> фраза-пароль -> PBKDF2-HMAC-SHA512(2048) -> seed(64)
//        -> BIP32 master -> деривация путей -> адреса -> сверка/вывод.
//
// Два режима (KernelParams.mode):
//   MODE_TARGET (восстановление): считаем ТОЛЬКО ETH-адрес (как сверяет -target
//       в monica_rs), сравниваем 20 байт с target, совпадения -> found-буфер.
//   MODE_FULL (полный перебор): считаем все 4 адреса строками в выходные слоты.
#include "address.cuh"
#include "pbkdf2_sha512.cuh"      // pbkdf2_hmac_sha512_64 (seed); тянет hmac/sha512
#include "../host/wordlist_data.h"
#include "../host/device_api.cuh"

// Словарь в constant-памяти (заполняется с хоста monica_upload_wordlist).
__constant__ char    c_words[BIP39_WORD_COUNT * BIP39_WORD_STRIDE];
__constant__ uint8_t c_wordlen[BIP39_WORD_COUNT];

// Сборка фразы-пароля в локальный буфер. Возвращает длину.
// Формат эталона: слова через один ASCII-пробел, без завершающего пробела.
DEV static uint32_t build_phrase(const uint16_t* idx, uint8_t* buf) {
    uint32_t p = 0;
    for (int w = 0; w < 12; w++) {
        if (w > 0) buf[p++] = ' ';
        uint16_t wi = idx[w];
        const char* src = &c_words[wi * BIP39_WORD_STRIDE];
        uint8_t len = c_wordlen[wi];
        for (uint8_t k = 0; k < len; k++) buf[p++] = (uint8_t)src[k];
    }
    return p;   // максимум 12*8 + 11 = 107 байт
}

__global__ void monica_kernel(KernelParams prm) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= prm.n) return;

    const uint16_t* idx = prm.indices + (size_t)tid * 12;

    // 1) фраза
    uint8_t phrase[112];
    uint32_t plen = build_phrase(idx, phrase);

    // 2) seed = PBKDF2-HMAC-SHA512(phrase, "mnemonic", 2048) [64 байта]
    uint8_t seed[64];
    pbkdf2_hmac_sha512_64(phrase, plen, (const uint8_t*)"mnemonic", 8, 2048, seed);

    // 3) BIP32 master
    bip32_node master;
    bip32_master(seed, &master);
    if (!master.valid) {
        if (prm.mode == MODE_FULL) prm.out_valid[tid] = 0;
        return;
    }

    if (prm.mode == MODE_TARGET) {
        // Только ETH: 20-байтный адрес, сравнение с target (регистр не важен).
        bip32_node n; bip32_derive_path(&master, PATH_ETH, 5, &n);
        if (!n.valid) return;
        uint8_t comp[33], unc[65];
        if (!secp256k1_pubkey_from_priv(&n.priv, comp, unc)) return;
        uint8_t kh[32];
        keccak256_small(unc + 1, 64, kh);
        bool match = true;
        #pragma unroll
        for (int i = 0; i < 20; i++) if (kh[12 + i] != prm.target20[i]) { match = false; break; }
        if (match) {
            uint32_t slot = atomicAdd(prm.found_count, 1u);
            if (slot < prm.found_cap) prm.found_idx[slot] = tid;
        }
        return;
    }

    // MODE_FULL: все адреса строками.
    char* L = prm.out_legacy + (size_t)tid * SLOT_LEGACY;
    char* S = prm.out_nested + (size_t)tid * SLOT_NESTED;
    char* N = prm.out_native + (size_t)tid * SLOT_NATIVE;
    char* E = prm.out_eth    + (size_t)tid * SLOT_ETH;
    bool ok = true;
    ok &= addr_legacy(&master, L, SLOT_LEGACY);
    ok &= addr_nested(&master, S, SLOT_NESTED);
    ok &= addr_native(&master, N, SLOT_NATIVE);
    if (prm.want_eth) {
        ok &= addr_eth(&master, E, SLOT_ETH);
    } else {
        E[0] = '\0';                 // -no-eth: пустой ETH-слот (как eth="" в CPU)
    }
    prm.out_valid[tid] = ok ? 1 : 0;
}

// ---- хост-обёртки (extern "C" для main.cu) --------------------------------
extern "C" int monica_upload_wordlist(const char* words_flat, const uint8_t* word_len) {
    cudaError_t e;
    e = cudaMemcpyToSymbol(c_words, words_flat,
                           BIP39_WORD_COUNT * BIP39_WORD_STRIDE);
    if (e != cudaSuccess) return (int)e;
    e = cudaMemcpyToSymbol(c_wordlen, word_len, BIP39_WORD_COUNT);
    return (int)e;
}

extern "C" int monica_launch(const KernelParams* prm, int threads_per_block) {
    if (threads_per_block <= 0) threads_per_block = 256;
    uint32_t blocks = (prm->n + threads_per_block - 1) / threads_per_block;
    monica_kernel<<<blocks, threads_per_block>>>(*prm);
    return (int)cudaGetLastError();
}
