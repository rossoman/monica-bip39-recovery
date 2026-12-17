// permute.hpp — генератор кандидатов на ХОСТЕ (чистый C++, без CUDA).
// Побайтовая копия логики monica_rs/src/main.rs:
//   - Heap's algorithm в ТОМ ЖЕ порядке (ключ шардинга raw_idx — до дедупа);
//   - дедуп перестановок (на случай повторяющихся слов во входе);
//   - last_word_candidates(): 128 валидных 12-х слов по контрольной сумме BIP39;
//   - фраза = 11 слов перестановки + 12-е слово, через один пробел.
//
// Эта логика НЕ зависит от GPU и используется также харнессом валидации.
#pragma once
#include <stdint.h>
#include <vector>
#include <array>
#include <string>
#include <functional>
#include <unordered_set>
#include "host_sha256.hpp"

namespace monica {

// 128 индексов валидных 12-х слов для перестановки из 11 индексов.
// Эталон: last_word_candidates(). Энтропия 11*11=121 бит + 7 бит tail = 128 бит.
inline void last_word_candidates(const uint16_t words11[11], uint16_t out128[128]) {
    uint8_t entropy[16]; for (int i = 0; i < 16; i++) entropy[i] = 0;
    int bitpos = 0;
    for (int w = 0; w < 11; w++) {
        uint16_t idx = words11[w];
        for (int b = 10; b >= 0; b--) {                 // 11 бит индекса, MSB-first
            if ((idx >> b) & 1) entropy[bitpos/8] |= 1 << (7 - (bitpos%8));
            bitpos++;
        }
    }
    for (int tail = 0; tail < 128; tail++) {
        uint8_t e[16]; for (int i = 0; i < 16; i++) e[i] = entropy[i];
        int bp = bitpos;
        for (int b = 6; b >= 0; b--) {                  // 7 бит tail
            if ((tail >> b) & 1) e[bp/8] |= 1 << (7 - (bp%8));
            bp++;
        }
        uint8_t h[32]; hostsha::sha256(e, 16, h);
        int checksum = h[0] >> 4;                        // старшие 4 бита
        out128[tail] = (uint16_t)((tail << 4) | checksum);
    }
}

// Есть ли повторы среди 11 входных слов (определяет необходимость дедупа).
inline bool has_duplicates(const uint16_t words11[11]) {
    for (int i = 0; i < 11; i++)
        for (int j = i+1; j < 11; j++)
            if (words11[i] == words11[j]) return true;
    return false;
}

// Коллбэк эмита кандидата: получает 12 индексов слов (11 перестановка + 12-е).
// Возвращает true = продолжать, false = остановить перебор.
using EmitFn = std::function<bool(const uint16_t idx12[12])>;

// Внутреннее состояние перебора.
struct Enumerator {
    uint16_t a[11];                 // текущая перестановка (изменяется Heap'ом)
    uint64_t from, to, limit;       // шард [from,to), лимит после дедупа
    uint64_t raw_idx = 0;           // позиция в Heap-последовательности (ключ шардинга)
    uint64_t produced = 0;          // отдано после дедупа/диапазона
    bool dedup = false;
    std::unordered_set<std::string> seen;
    EmitFn emit;

    // Ключ дедупа — 22 байта из 11 индексов (идентично уникальности join(" ")).
    std::string key() const {
        std::string s; s.resize(22);
        for (int i = 0; i < 11; i++) {
            s[2*i]   = (char)(a[i] & 0xff);
            s[2*i+1] = (char)(a[i] >> 8);
        }
        return s;
    }

    // Обработка одной перестановки. Возвращает false => остановить Heap.
    bool visit() {
        uint64_t idx = raw_idx++;
        if (idx < from) return true;                    // ниже шарда — пропуск без крипто
        if (to > 0 && idx >= to) return false;          // выше — стоп
        if (limit > 0 && produced >= limit) return false;
        if (dedup) {
            std::string k = key();
            if (!seen.insert(k).second) return true;     // дубликат — пропуск
        }
        produced++;

        uint16_t cands[128];
        last_word_candidates(a, cands);
        uint16_t idx12[12];
        for (int i = 0; i < 11; i++) idx12[i] = a[i];
        for (int c = 0; c < 128; c++) {
            idx12[11] = cands[c];
            if (!emit(idx12)) return false;
        }
        return true;
    }

    // Рекурсивный Heap (идентичен generate() в Rust).
    bool generate(int k) {
        if (k == 1) return visit();
        for (int i = 0; i < k; i++) {
            if (!generate(k - 1)) return false;
            if (k % 2 == 0) { uint16_t t=a[i]; a[i]=a[k-1]; a[k-1]=t; }
            else            { uint16_t t=a[0]; a[0]=a[k-1]; a[k-1]=t; }
        }
        return true;
    }
};

// Точка входа: перебрать все кандидаты для 11 слов в диапазоне [from,to), лимит.
inline void enumerate(const uint16_t words11[11],
                      uint64_t from, uint64_t to, uint64_t limit,
                      EmitFn emit) {
    Enumerator e;
    for (int i = 0; i < 11; i++) e.a[i] = words11[i];
    e.from = from; e.to = to; e.limit = limit;
    e.dedup = has_duplicates(words11);
    e.emit = std::move(emit);
    e.generate(11);
}

} // namespace monica
