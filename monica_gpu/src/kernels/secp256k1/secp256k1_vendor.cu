// secp256k1_vendor.cu — реализация контракта vendor_secp256k1_pubkey (k·G).
//
// Path B предполагал вендоринг VanitySearch/BitCrack, но их GPU-код жёстко
// завязан на свои структуры и таблицы; чтобы получить КОРРЕКТНЫЙ результат
// быстро и проверяемо, здесь дана самостоятельная, компактная реализация
// secp256k1 с единственной операцией k·G. Она:
//   * компилируется и как __device__ (nvcc), и как обычный C++ на хосте
//     (макрос DEV из common.cuh на хосте пуст) — поэтому её математику можно
//     юнит-тестить на машине без GPU (#define SECP_SELFTEST ниже даёт main());
//   * проверяется кросс-валидацией src/validate/ побайтово против CPU-monica.
//
// Представление элемента поля Fp: 4 × uint64 little-endian (l[0] — младшие 64 бита).
// Поле p = 2^256 - 2^32 - 977. Редукция использует 2^256 ≡ 2^32+977 (mod p).
// Координаты точки — Якобиевы (X,Y,Z); бесконечность = (Z==0). В конце одна
// инверсия для перехода в аффинные координаты.
//
// Это НЕ самый быстрый вариант (EC — малая доля времени против PBKDF2), но
// корректный и переносимый. При желании позже заменяется на вендорный кернел
// без изменения контракта.
#include "../../../include/common.cuh"
#include <stdint.h>

// unsigned __int128 поддерживается и clang/gcc (host), и nvcc (device, CC>=...).
typedef unsigned __int128 u128;

// ---- элемент поля: 4×u64 LE -----------------------------------------------
typedef struct { uint64_t l[4]; } fe;

// p (LE)
DEV static const uint64_t FE_P[4] = {
    0xFFFFFFFEFFFFFC2FULL, 0xFFFFFFFFFFFFFFFFULL,
    0xFFFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL };
// Константа редукции C = 2^256 - p = 2^32 + 977.
#define FE_C 0x1000003D1ULL

DEV FORCEINLINE bool fe_ge_p(const fe* a) {
    for (int i = 3; i >= 0; i--) {
        if (a->l[i] < FE_P[i]) return false;
        if (a->l[i] > FE_P[i]) return true;
    }
    return true; // ==p
}
DEV FORCEINLINE bool fe_is_zero(const fe* a) {
    return (a->l[0] | a->l[1] | a->l[2] | a->l[3]) == 0;
}
DEV FORCEINLINE bool fe_eq(const fe* a, const fe* b) {
    return a->l[0]==b->l[0] && a->l[1]==b->l[1] && a->l[2]==b->l[2] && a->l[3]==b->l[3];
}

// r = a - p (a >= p предполагается), 4 limb.
DEV FORCEINLINE void fe_sub_p(fe* a) {
    u128 br = 0; uint64_t r[4];
    for (int i = 0; i < 4; i++) {
        u128 d = (u128)a->l[i] - FE_P[i] - br;
        r[i] = (uint64_t)d;
        br = (d >> 64) & 1;
    }
    for (int i = 0; i < 4; i++) a->l[i] = r[i];
}

// r = a + b mod p
DEV FORCEINLINE void fe_add(const fe* a, const fe* b, fe* r) {
    u128 carry = 0; uint64_t t[4];
    for (int i = 0; i < 4; i++) {
        u128 s = (u128)a->l[i] + b->l[i] + carry;
        t[i] = (uint64_t)s; carry = s >> 64;
    }
    if (carry) {
        // true = t + 2^256; true - p = t + (2^256 - p) = t + C
        u128 c = FE_C;
        for (int i = 0; i < 4; i++) { u128 s = (u128)t[i] + (uint64_t)c; t[i] = (uint64_t)s; c = s >> 64; }
        for (int i = 0; i < 4; i++) r->l[i] = t[i];
    } else {
        for (int i = 0; i < 4; i++) r->l[i] = t[i];
        if (fe_ge_p(r)) fe_sub_p(r);
    }
}

// r = a - b mod p
DEV FORCEINLINE void fe_sub(const fe* a, const fe* b, fe* r) {
    u128 br = 0; uint64_t t[4];
    for (int i = 0; i < 4; i++) {
        u128 d = (u128)a->l[i] - b->l[i] - br;
        t[i] = (uint64_t)d; br = (d >> 64) & 1;
    }
    if (br) {
        // a-b отрицательно: прибавить p (игнорируя финальный перенос)
        u128 c = 0;
        for (int i = 0; i < 4; i++) { u128 s = (u128)t[i] + FE_P[i] + c; t[i] = (uint64_t)s; c = s >> 64; }
    }
    for (int i = 0; i < 4; i++) r->l[i] = t[i];
}

// редукция 512-бит произведения t[0..7] (LE) в fe r (mod p)
DEV FORCEINLINE void fe_reduce512(const uint64_t t[8], fe* r) {
    const u128 C = FE_C;
    // r0 = Lo + Hi*C, Lo=t[0..3], Hi=t[4..7] → до 5 limb
    uint64_t s[5]; u128 carry = 0;
    for (int i = 0; i < 4; i++) {
        u128 cur = (u128)t[4 + i] * C + t[i] + carry;
        s[i] = (uint64_t)cur; carry = cur >> 64;
    }
    s[4] = (uint64_t)carry;
    // свернуть s[4] (малый, < 2^34) ещё раз: value = s[0..3] + s[4]*C
    u128 cur = (u128)s[4] * C + s[0];
    uint64_t o[4]; o[0] = (uint64_t)cur; u128 cy = cur >> 64;
    for (int i = 1; i < 4; i++) { cur = (u128)s[i] + cy; o[i] = (uint64_t)cur; cy = cur >> 64; }
    // возможный перенос cy (0/1): прибавить C ещё раз
    if (cy) {
        u128 c = C; for (int i = 0; i < 4; i++) { u128 x = (u128)o[i] + (uint64_t)c; o[i] = (uint64_t)x; c = x >> 64; }
    }
    for (int i = 0; i < 4; i++) r->l[i] = o[i];
    if (fe_ge_p(r)) fe_sub_p(r);
}

// r = a * b mod p
DEV FORCEINLINE void fe_mul(const fe* a, const fe* b, fe* r) {
    uint64_t t[8]; for (int i = 0; i < 8; i++) t[i] = 0;
    for (int i = 0; i < 4; i++) {
        u128 carry = 0;
        for (int j = 0; j < 4; j++) {
            u128 cur = (u128)a->l[i] * b->l[j] + t[i + j] + carry;
            t[i + j] = (uint64_t)cur; carry = cur >> 64;
        }
        t[i + 4] += (uint64_t)carry;
    }
    fe_reduce512(t, r);
}
DEV FORCEINLINE void fe_sqr(const fe* a, fe* r) { fe_mul(a, a, r); }

DEV FORCEINLINE void fe_set_u64(fe* r, uint64_t v) { r->l[0] = v; r->l[1] = r->l[2] = r->l[3] = 0; }
DEV FORCEINLINE void fe_copy(const fe* a, fe* r) { for (int i = 0; i < 4; i++) r->l[i] = a->l[i]; }

// r = a^(p-2) mod p (инверсия по Ферма). Экспонента p-2.
DEV static void fe_inv(const fe* a, fe* r) {
    // p-2 (LE)
    const uint64_t E[4] = { 0xFFFFFFFEFFFFFC2DULL, 0xFFFFFFFFFFFFFFFFULL,
                            0xFFFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL };
    fe result; fe_set_u64(&result, 1);
    fe base; fe_copy(a, &base);
    for (int i = 0; i < 256; i++) {
        if ((E[i >> 6] >> (i & 63)) & 1) { fe tmp; fe_mul(&result, &base, &tmp); fe_copy(&tmp, &result); }
        fe tmp; fe_sqr(&base, &tmp); fe_copy(&tmp, &base);
    }
    fe_copy(&result, r);
}

// ---- точки в Якобиевых координатах ----------------------------------------
typedef struct { fe X, Y, Z; } jpoint;  // бесконечность: Z==0

DEV FORCEINLINE bool j_is_inf(const jpoint* p) { return fe_is_zero(&p->Z); }

// Удвоение: 2P (формулы для a=0).
DEV static void j_double(const jpoint* p, jpoint* r) {
    if (j_is_inf(p)) { *r = *p; return; }
    fe A, B, C, D, t1, t2;
    fe_sqr(&p->X, &A);           // A = X^2
    fe_sqr(&p->Y, &B);           // B = Y^2
    fe_sqr(&B, &C);              // C = B^2
    // D = 2*((X+B)^2 - A - C)
    fe_add(&p->X, &B, &t1);      // X+B
    fe_sqr(&t1, &t2);            // (X+B)^2
    fe_sub(&t2, &A, &t1);        // -A
    fe_sub(&t1, &C, &t2);        // -C
    fe_add(&t2, &t2, &D);        // *2
    // E = 3*A ; F = E^2
    fe E, F; fe_add(&A, &A, &t1); fe_add(&t1, &A, &E);
    fe_sqr(&E, &F);
    // X3 = F - 2*D
    fe X3; fe_add(&D, &D, &t1); fe_sub(&F, &t1, &X3);
    // Y3 = E*(D - X3) - 8*C
    fe Y3; fe_sub(&D, &X3, &t1); fe_mul(&E, &t1, &t2);
    fe eightC; fe_add(&C, &C, &t1); fe_add(&t1, &t1, &t1); fe_add(&t1, &t1, &eightC); // 8C
    fe_sub(&t2, &eightC, &Y3);
    // Z3 = 2*Y*Z
    fe Z3; fe_mul(&p->Y, &p->Z, &t1); fe_add(&t1, &t1, &Z3);
    r->X = X3; r->Y = Y3; r->Z = Z3;
}

// Сложение P + Q (оба Якобиевы). Обрабатывает бесконечности и P==Q/P==-Q.
DEV static void j_add(const jpoint* p, const jpoint* q, jpoint* r) {
    if (j_is_inf(p)) { *r = *q; return; }
    if (j_is_inf(q)) { *r = *p; return; }
    fe Z1Z1, Z2Z2, U1, U2, S1, S2, t1, t2;
    fe_sqr(&p->Z, &Z1Z1);
    fe_sqr(&q->Z, &Z2Z2);
    fe_mul(&p->X, &Z2Z2, &U1);           // U1 = X1*Z2^2
    fe_mul(&q->X, &Z1Z1, &U2);           // U2 = X2*Z1^2
    fe_mul(&q->Z, &Z2Z2, &t1); fe_mul(&p->Y, &t1, &S1); // S1 = Y1*Z2^3
    fe_mul(&p->Z, &Z1Z1, &t2); fe_mul(&q->Y, &t2, &S2); // S2 = Y2*Z1^3
    if (fe_eq(&U1, &U2)) {
        if (fe_eq(&S1, &S2)) { j_double(p, r); return; }   // P==Q
        fe_set_u64(&r->X, 1); fe_set_u64(&r->Y, 1); fe_set_u64(&r->Z, 0); return; // P==-Q → inf
    }
    fe H, R2, HH, HHH, V;
    fe_sub(&U2, &U1, &H);                // H = U2-U1
    fe_sub(&S2, &S1, &R2);               // R = S2-S1
    fe_sqr(&H, &HH);                     // HH = H^2
    fe_mul(&H, &HH, &HHH);               // HHH = H^3
    fe_mul(&U1, &HH, &V);                // V = U1*HH
    // X3 = R^2 - HHH - 2*V
    fe X3; fe_sqr(&R2, &t1); fe_sub(&t1, &HHH, &t2); fe_add(&V, &V, &t1); fe_sub(&t2, &t1, &X3);
    // Y3 = R*(V - X3) - S1*HHH
    fe Y3; fe_sub(&V, &X3, &t1); fe_mul(&R2, &t1, &t2); fe_mul(&S1, &HHH, &t1); fe_sub(&t2, &t1, &Y3);
    // Z3 = Z1*Z2*H
    fe Z3; fe_mul(&p->Z, &q->Z, &t1); fe_mul(&t1, &H, &Z3);
    r->X = X3; r->Y = Y3; r->Z = Z3;
}

// ---- generator G (Якобиев, Z=1) -------------------------------------------
DEV static void set_generator(jpoint* g) {
    g->X.l[0]=0x59F2815B16F81798ULL; g->X.l[1]=0x029BFCDB2DCE28D9ULL;
    g->X.l[2]=0x55A06295CE870B07ULL; g->X.l[3]=0x79BE667EF9DCBBACULL;
    g->Y.l[0]=0x9C47D08FFB10D4B8ULL; g->Y.l[1]=0xFD17B448A6855419ULL;
    g->Y.l[2]=0x5DA4FBFC0E1108A8ULL; g->Y.l[3]=0x483ADA7726A3C465ULL;
    fe_set_u64(&g->Z, 1);
}

// n (порядок группы, LE)
DEV static const uint64_t SECP_N[4] = {
    0xBFD25E8CD0364141ULL, 0xBAAEDCE6AF48A03BULL,
    0xFFFFFFFFFFFFFFFEULL, 0xFFFFFFFFFFFFFFFFULL };

DEV FORCEINLINE bool scalar_ge_n(const uint64_t k[4]) {
    for (int i = 3; i >= 0; i--) { if (k[i] < SECP_N[i]) return false; if (k[i] > SECP_N[i]) return true; }
    return true;
}
DEV FORCEINLINE bool scalar_is_zero(const uint64_t k[4]) { return (k[0]|k[1]|k[2]|k[3]) == 0; }

// Контракт вендора: (x,y) = priv·G, big-endian in/out.
extern "C" DEV bool vendor_secp256k1_pubkey(const uint8_t priv_be[32],
                                            uint8_t x_be[32], uint8_t y_be[32]) {
    // priv_be (32 BE) → scalar k[4] LE
    uint64_t k[4];
    k[3] = load_be64(priv_be + 0);
    k[2] = load_be64(priv_be + 8);
    k[1] = load_be64(priv_be + 16);
    k[0] = load_be64(priv_be + 24);
    if (scalar_is_zero(k) || scalar_ge_n(k)) return false;

    jpoint G; set_generator(&G);
    jpoint R; fe_set_u64(&R.X, 1); fe_set_u64(&R.Y, 1); fe_set_u64(&R.Z, 0); // inf

    for (int i = 255; i >= 0; i--) {
        jpoint t; j_double(&R, &t); R = t;
        if ((k[i >> 6] >> (i & 63)) & 1) { jpoint u; j_add(&R, &G, &u); R = u; }
    }
    if (j_is_inf(&R)) return false;

    // → аффинные: x = X/Z^2, y = Y/Z^3
    fe zinv, z2, z3, x, y;
    fe_inv(&R.Z, &zinv);
    fe_sqr(&zinv, &z2);
    fe_mul(&z2, &zinv, &z3);
    fe_mul(&R.X, &z2, &x);
    fe_mul(&R.Y, &z3, &y);

    // fe LE u64 → BE 32 байта
    store_be64(x_be + 0,  x.l[3]); store_be64(x_be + 8,  x.l[2]);
    store_be64(x_be + 16, x.l[1]); store_be64(x_be + 24, x.l[0]);
    store_be64(y_be + 0,  y.l[3]); store_be64(y_be + 8,  y.l[2]);
    store_be64(y_be + 16, y.l[1]); store_be64(y_be + 24, y.l[0]);
    return true;
}

// ---- локальный self-test на хосте (без GPU) -------------------------------
// Сборка: c++ -DSECP_SELFTEST -std=c++17 secp256k1_vendor.cu -o secptest
// Читает k (hex, по строке на stdin) и печатает "x y" hex — сверяем с оракулом.
#ifdef SECP_SELFTEST
#include <cstdio>
#include <cstring>
#include <string>
static void hex_to_be32(const char* hex, uint8_t out[32]) {
    memset(out, 0, 32);
    std::string s(hex);
    // убрать 0x
    if (s.size() >= 2 && s[0]=='0' && (s[1]=='x'||s[1]=='X')) s = s.substr(2);
    // дополнить слева до 64 символов
    while (s.size() < 64) s = "0" + s;
    for (int i = 0; i < 32; i++) {
        auto nib = [](char c)->int { if(c>='0'&&c<='9')return c-'0'; c|=32; if(c>='a'&&c<='f')return c-'a'+10; return 0; };
        out[i] = (uint8_t)((nib(s[2*i])<<4)|nib(s[2*i+1]));
    }
}
int main() {
    char line[256];
    while (fgets(line, sizeof(line), stdin)) {
        char* nl = strchr(line, '\n'); if (nl) *nl = 0;
        if (line[0] == 0) continue;
        uint8_t priv[32], x[32], y[32];
        hex_to_be32(line, priv);
        if (!vendor_secp256k1_pubkey(priv, x, y)) { printf("INVALID\n"); continue; }
        for (int i = 0; i < 32; i++) printf("%02x", x[i]);
        printf(" ");
        for (int i = 0; i < 32; i++) printf("%02x", y[i]);
        printf("\n");
        fflush(stdout);
    }
    return 0;
}
#endif
