// host_wordlist.hpp — доступ к BIP39-словарю на хосте (индексы идентичны GPU и CPU).
#pragma once
#include <stdint.h>
#include <string>
#include <unordered_map>
#include "wordlist_data.h"

namespace monica {

inline const char* word_at(uint16_t idx) {
    return &BIP39_WORDS[(size_t)idx * BIP39_WORD_STRIDE];
}

inline const std::unordered_map<std::string, uint16_t>& word_map() {
    static std::unordered_map<std::string, uint16_t> m = []{
        std::unordered_map<std::string, uint16_t> t;
        t.reserve(BIP39_WORD_COUNT * 2);
        for (uint16_t i = 0; i < BIP39_WORD_COUNT; i++) t.emplace(word_at(i), i);
        return t;
    }();
    return m;
}

// Возвращает индекс слова или -1, если нет в BIP39.
inline int word_index(const std::string& w) {
    auto& m = word_map();
    auto it = m.find(w);
    return it == m.end() ? -1 : (int)it->second;
}

} // namespace monica
