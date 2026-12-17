// device_api.cuh — общий интерфейс хост<->устройство (виден и kernel'у, и main).
// KernelParams и константы слотов живут здесь; __constant__ словарь и обёртки
// запуска — в candidate_kernel.cu.
#pragma once
#include <stdint.h>

#define MODE_TARGET 0
#define MODE_FULL   1

#define SLOT_LEGACY 40
#define SLOT_NESTED 40
#define SLOT_NATIVE 48
#define SLOT_ETH    48

struct KernelParams {
    const uint16_t* indices;    // device: [n*12] индексы слов
    uint32_t        n;
    int             mode;
    int             want_eth;   // MODE_FULL: 0 => не считать ETH (флаг -no-eth)
    uint8_t         target20[20];

    // MODE_TARGET
    uint32_t*       found_count; // device: atomic счётчик
    uint32_t*       found_idx;   // device: [found_cap]
    uint32_t        found_cap;

    // MODE_FULL
    char*           out_legacy;  // device: [n*SLOT_LEGACY]
    char*           out_nested;
    char*           out_native;
    char*           out_eth;
    uint8_t*        out_valid;   // device: [n]
};

#ifdef __cplusplus
extern "C" {
#endif

// Заливает словарь в constant-память устройства (вызвать один раз на старте).
//   words_flat:  BIP39_WORDS   (BIP39_WORD_COUNT*BIP39_WORD_STRIDE байт)
//   word_len:    BIP39_WORD_LEN(BIP39_WORD_COUNT байт)
// Возвращает 0 при успехе, иначе код ошибки CUDA.
int monica_upload_wordlist(const char* words_flat, const uint8_t* word_len);

// Запуск ядра на готовом device-батче. threads_per_block по умолчанию 256.
// Возвращает код ошибки CUDA (0 = ok). Синхронизацию делает вызывающий.
int monica_launch(const KernelParams* prm, int threads_per_block);

#ifdef __cplusplus
}
#endif
