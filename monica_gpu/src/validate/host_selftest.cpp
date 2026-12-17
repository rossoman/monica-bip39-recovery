// host_selftest.cpp — проверка ГЕНЕРАТОРА кандидатов на хосте (без GPU, собирается на Маке).
//
// Доказывает, что permute.hpp (Heap-порядок, дедуп, шардинг, 128 валидных 12-х
// слов) побайтово совпадает с monica_rs. Печатает фразы кандидатов — их можно
// продиффить с выводом эталонной CPU-monica (см. cross_check.sh, шаг 1).
//
// Сборка/запуск (Mac/Linux, без CUDA):
//   c++ -std=c++17 -O2 -I../host src/validate/host_selftest.cpp -o host_selftest
//   ./host_selftest -words "<11 слов>" [-from N] [-to M] [-limit K]
//
// Режимы:
//   (по умолчанию) печатает фразы кандидатов по одной в строке;
//   -count         печатает только число кандидатов (для быстрой сверки объёма).
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <string>
#include <vector>
#include <cctype>
#include "../host/host_wordlist.hpp"
#include "../host/permute.hpp"

int main(int argc, char** argv) {
    std::string words_input;
    uint64_t from = 0, to = 0, limit = 0;
    bool count_only = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-words" && i+1 < argc) words_input = argv[++i];
        else if (a == "-from" && i+1 < argc) from = strtoull(argv[++i], nullptr, 10);
        else if (a == "-to" && i+1 < argc) to = strtoull(argv[++i], nullptr, 10);
        else if (a == "-limit" && i+1 < argc) limit = strtoull(argv[++i], nullptr, 10);
        else if (a == "-count") count_only = true;
    }
    std::vector<std::string> words;
    { std::string cur; for (char c : words_input) {
        if (isspace((unsigned char)c)) { if (!cur.empty()){words.push_back(cur);cur.clear();} }
        else cur += (char)tolower(c);
      } if (!cur.empty()) words.push_back(cur); }
    if (words.size() != 11) { fprintf(stderr, "нужно 11 слов, дано %zu\n", words.size()); return 1; }

    uint16_t w11[11];
    for (int i = 0; i < 11; i++) {
        int idx = monica::word_index(words[i]);
        if (idx < 0) { fprintf(stderr, "не BIP39: %s\n", words[i].c_str()); return 1; }
        w11[i] = (uint16_t)idx;
    }

    uint64_t n = 0;
    monica::enumerate(w11, from, to, limit, [&](const uint16_t idx12[12]) -> bool {
        n++;
        if (!count_only) {
            std::string phrase;
            for (int w = 0; w < 12; w++) { if (w) phrase += ' '; phrase += monica::word_at(idx12[w]); }
            printf("%s\n", phrase.c_str());
        }
        return true;
    });
    if (count_only) printf("%llu\n", (unsigned long long)n);
    else fprintf(stderr, "кандидатов: %llu\n", (unsigned long long)n);
    return 0;
}
