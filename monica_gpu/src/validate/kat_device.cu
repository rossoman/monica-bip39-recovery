// kat_device.cu — Known-Answer Tests для устройства (собирается ТОЛЬКО на GPU-боксе).
//
// Первый уровень защиты от тихих багов: проверяем примитивы на канонических
// векторах ДО того, как доверять результату перебора. Если хоть один KAT красный —
// адреса считать нельзя, «не найдено» ничего не значит.
//
// Второй уровень (адреса фраза->адрес на большой выборке) — в cross_check.sh
// против эталонной CPU-monica.
//
// Сборка (на GPU-боксе):
//   nvcc -O2 -I../../include -I../host src/validate/kat_device.cu \
//        secp256k1/secp256k1_vendor.cu -o kat && ./kat
#include <cstdio>
#include <cstdint>
#include <cstring>
#include "../kernels/sha512.cuh"
#include "../kernels/sha256.cuh"
#include "../kernels/keccak256.cuh"
#include "../kernels/pbkdf2_sha512.cuh"
#include "../kernels/bech32.cuh"
#include "../kernels/base58.cuh"
#include "../kernels/secp256k1/secp256k1_device.cuh"

__device__ static bool eq(const uint8_t* a, const uint8_t* b, int n) {
    for (int i = 0; i < n; i++) if (a[i] != b[i]) return false;
    return true;
}
__device__ static void hexdump(const char* tag, const uint8_t* b, int n) {
    printf("%s ", tag);
    for (int i = 0; i < n; i++) printf("%02x", b[i]);
    printf("\n");
}

// Канонические ожидаемые значения.
__device__ __constant__ static const uint8_t SHA512_ABC[64] = {
    0xdd,0xaf,0x35,0xa1,0x93,0x61,0x7a,0xba,0xcc,0x41,0x73,0x49,0xae,0x20,0x41,0x31,
    0x12,0xe6,0xfa,0x4e,0x89,0xa9,0x7e,0xa2,0x0a,0x9e,0xee,0xe6,0x4b,0x55,0xd3,0x9a,
    0x21,0x92,0x99,0x2a,0x27,0x4f,0xc1,0xa8,0x36,0xba,0x3c,0x23,0xa3,0xfe,0xeb,0xbd,
    0x45,0x4d,0x44,0x23,0x64,0x3c,0xe8,0x0e,0x2a,0x9a,0xc9,0x4f,0xa5,0x4c,0xa4,0x9f };
// Keccak-256("") (НЕ SHA3) — tiny-keccak Keccak::v256 даёт именно это.
__device__ __constant__ static const uint8_t KECCAK_EMPTY[32] = {
    0xc5,0xd2,0x46,0x01,0x86,0xf7,0x23,0x3c,0x92,0x7e,0x7d,0xb2,0xdc,0xc7,0x03,0xc0,
    0xe5,0x00,0xb6,0x53,0xca,0x82,0x27,0x3b,0x7b,0xfa,0xd8,0x04,0x5d,0x85,0xa4,0x70 };
// BIP39 seed для "abandon ... about" (11×abandon+about), passphrase пустая ("mnemonic").
// Эталон BIP39 (Trezor test vectors).
__device__ __constant__ static const uint8_t BIP39_SEED_ABANDON[64] = {
    0x5e,0xb0,0x0b,0xbd,0xdc,0xf0,0x69,0x08,0x48,0x89,0xa8,0xab,0x91,0x55,0x56,0x81,
    0x65,0xf5,0xc4,0x53,0xcc,0xb8,0x5e,0x70,0x81,0x1a,0xae,0xd6,0xf6,0xda,0x5f,0xc1,
    0x9a,0x5a,0xc4,0x0b,0x38,0x9c,0xd3,0x70,0xd0,0x86,0x20,0x6d,0xec,0x8a,0xa6,0xc4,
    0x3d,0xae,0xa6,0x69,0x0f,0x20,0xad,0x3d,0x8d,0x48,0xb2,0xd2,0xce,0x9e,0x38,0xe4 };
// Pubkey для privkey=1 (генератор G), сжатый 0x02||Gx.
__device__ __constant__ static const uint8_t SECP_G_COMPRESSED[33] = {
    0x02,0x79,0xbe,0x66,0x7e,0xf9,0xdc,0xbb,0xac,0x55,0xa0,0x62,0x95,0xce,0x87,0x0b,
    0x07,0x02,0x9b,0xfc,0xdb,0x2d,0xce,0x28,0xd9,0x59,0xf2,0x81,0x5b,0x16,0xf8,0x17,0x98 };

__global__ void run_kats(int* fail) {
    int f = 0;

    // SHA-512("abc")
    { uint8_t out[64]; sha512((const uint8_t*)"abc", 3, out);
      if (!eq(out, SHA512_ABC, 64)) { printf("FAIL sha512(abc)\n"); hexdump("got", out, 64); f++; }
      else printf("ok   sha512(abc)\n"); }

    // Keccak-256("")
    { uint8_t out[32]; keccak256_small((const uint8_t*)"", 0, out);
      if (!eq(out, KECCAK_EMPTY, 32)) { printf("FAIL keccak256()\n"); hexdump("got", out, 32); f++; }
      else printf("ok   keccak256(empty)\n"); }

    // PBKDF2-HMAC-SHA512(abandon-mnemonic, "mnemonic", 2048) == BIP39 seed
    { const char m[] = "abandon abandon abandon abandon abandon abandon "
                       "abandon abandon abandon abandon abandon about";
      uint8_t seed[64];
      pbkdf2_hmac_sha512_64((const uint8_t*)m, (uint32_t)(sizeof(m) - 1),
                            (const uint8_t*)"mnemonic", 8, 2048, seed);
      if (!eq(seed, BIP39_SEED_ABANDON, 64)) { printf("FAIL pbkdf2 bip39 seed\n"); hexdump("got", seed, 64); f++; }
      else printf("ok   pbkdf2 bip39 seed\n"); }

    // secp256k1: privkey=1 -> G (проверяет вендорный EC + нашу сериализацию)
    { u256 k; for (int i=0;i<8;i++) k.w[i]=0; k.w[7]=1;
      uint8_t comp[33], unc[65];
      if (!secp256k1_pubkey_from_priv(&k, comp, unc)) { printf("FAIL secp256k1 k=1 (infinity)\n"); f++; }
      else if (!eq(comp, SECP_G_COMPRESSED, 33)) { printf("FAIL secp256k1 k=1 pubkey\n"); hexdump("got", comp, 33); f++; }
      else printf("ok   secp256k1 k=1 -> G\n"); }

    *fail = f;
}

int main() {
    int* d_fail; cudaMalloc(&d_fail, sizeof(int));
    run_kats<<<1,1>>>(d_fail);
    cudaError_t e = cudaDeviceSynchronize();
    if (e != cudaSuccess) { printf("CUDA error: %s\n", cudaGetErrorString(e)); return 2; }
    int fail = 0; cudaMemcpy(&fail, d_fail, sizeof(int), cudaMemcpyDeviceToHost);
    printf(fail ? "\n❌ KAT FAILED: %d\n" : "\n✅ KAT PASSED\n", fail);
    return fail ? 1 : 0;
}
