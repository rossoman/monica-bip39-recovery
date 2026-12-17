// main.cu — хост-оркестрация monica_gpu.
//
// Интерфейс флагов 1:1 с CPU-версией (monica_rs), чтобы GPU-воркер вставал в тот
// же пулл-центр (center.py / agent.sh) без изменений в скриптах:
//   -words "<11 слов>"   11 известных слов (порядок неизвестен); если пусто — спросит stdin
//   -target <eth-addr>   режим восстановления: писать только совпавшие фразы (found.txt)
//   -from <N> -to <M>    шард по индексу перестановки Heap (raw_idx), как в CPU
//   -out <dir>           каталог результатов (по умолчанию results; в API-режиме не создаётся)
//   -limit <N>           ограничение числа перестановок (после дедупа)
//   -no-eth              не считать ETH (быстрее; wallets.txt без ETH-поля)
//   -api <url>           POST группами {"groups":[{"id","comment","addresses"}]}
//                        одним запросом в конце; файлы в этом режиме не пишутся
//   -api-token <t>       Bearer-токен для -api
//   -keep-files          писать wallets.txt/addresses.txt даже с -api (отладка)
//   -no-files            не писать файлы (эквивалент поведения -api по умолчанию)
//   -nice <N>            приоритет процесса (Unix; на Windows игнор)
//   -workers <N>         принимается для совместимости, на GPU не используется
//   -gpu-batch <N>       кандидатов на один запуск ядра (GPU-специфично, по умолч. 1<<20)
//   -tpb <N>             потоков на блок (по умолчанию 256)
//   -device <N>          номер CUDA-устройства
//   -full                полный перебор (все адреса) даже без -target
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>
#include <ctime>
#include <cctype>
#include <cuda_runtime.h>
#if defined(__unix__) || defined(__APPLE__)
#include <sys/resource.h>
#include <time.h>     // nanosleep
#include <unistd.h>
#endif

#include "device_api.cuh"
#include "wordlist_data.h"
#include "host_wordlist.hpp"
#include "permute.hpp"

#define CUDA_OK(call) do { \
    cudaError_t _e = (call); \
    if (_e != cudaSuccess) { \
        fprintf(stderr, "CUDA error %s:%d: %s\n", __FILE__, __LINE__, cudaGetErrorString(_e)); \
        exit(1); \
    } } while (0)

// Парсинг ETH-адреса "0x…40hex" -> 20 байт.
static bool parse_eth_target(const std::string& s, uint8_t out[20]) {
    const char* p = s.c_str();
    if (s.size() >= 2 && p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) p += 2;
    std::string hex(p);
    if (hex.size() != 40) return false;
    auto nib = [](char c)->int {
        if (c >= '0' && c <= '9') return c - '0';
        c = (char)tolower(c);
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        return -1;
    };
    for (int i = 0; i < 20; i++) {
        int hi = nib(hex[2*i]), lo = nib(hex[2*i+1]);
        if (hi < 0 || lo < 0) return false;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return true;
}

struct WalletRec {
    std::string phrase;
    std::string legacy, nested, native, eth; // eth пустой, если -no-eth
};

// FNV-1a 64-bit -> 16 hex. Детерминированный id группы:
// одинаковый у одной фразы на всех ретраях и в failed-файле -> дедуп на сервере.
static std::string phrase_id(const std::string& s) {
    uint64_t h = 1469598103934665603ULL;
    for (unsigned char c : s) { h ^= c; h *= 1099511628211ULL; }
    char buf[17];
    snprintf(buf, sizeof(buf), "%016llx", (unsigned long long)h);
    return std::string(buf);
}

static bool post_wallets(const std::string& url, const std::string& token,
                         const std::vector<WalletRec>& recs) {
    if (recs.empty()) return true;

    std::string body = "{\"groups\":[";
    for (size_t i = 0; i < recs.size(); i++) {
        if (i) body += ',';
        const auto& r = recs[i];
        body += "{\"id\":\"";    body += phrase_id(r.phrase); body += "\",";
        body += "\"comment\":\""; body += r.phrase;            body += "\",";
        body += "\"addresses\":[\""; body += r.legacy;
        body += "\",\"";             body += r.nested;
        body += "\",\"";             body += r.native;
        if (!r.eth.empty()) { body += "\",\""; body += r.eth; }
        body += "\"]}";
    }
    body += "]}";

    // curl -f: ненулевой код при HTTP>=400 (как ureq, который трактует 4xx/5xx как Err).
    std::string cmd = "curl -sS -f -X POST -H 'Content-Type: application/json' ";
    if (!token.empty()) cmd += "-H 'Authorization: Bearer " + token + "' ";
    cmd += "--data-binary @- '" + url + "' >/dev/null";

    for (int attempt = 0; attempt < 3; attempt++) {
        FILE* p = popen(cmd.c_str(), "w");
        if (p) {
            fwrite(body.data(), 1, body.size(), p);
            int rc = pclose(p);
            if (rc == 0) return true;
        }
        fprintf(stderr, "\n⚠️ API POST не удался (попытка %d/3)\n", attempt + 1);
        struct timespec ts{0, 0}; ts.tv_sec = 0; ts.tv_nsec = 500L * 1000000L * (attempt + 1);
        nanosleep(&ts, nullptr);
    }
    FILE* f = fopen("failed_wallets.txt", "a");
    if (f) {
        for (auto& r : recs)
            fprintf(f, "%s;%s;%s;%s;%s\n", r.phrase.c_str(), r.legacy.c_str(),
                    r.nested.c_str(), r.native.c_str(), r.eth.c_str());
        fclose(f);
    }
    fprintf(stderr, "\n⚠️ Батч из %zu фраз сохранён в failed_wallets.txt\n", recs.size());
    return false;
}

int main(int argc, char** argv) {
    std::string words_input, out_base = "results", target_str, api, api_token;
    uint64_t from = 0, to = 0, limit = 0;
    uint32_t gpu_batch = 1u << 20;      // -gpu-batch: кандидатов на запуск ядра
    int tpb = 256, device = 0, nice_val = 10;
    bool want_full = false, have_target = false, have_api = false, want_eth = true;
    bool want_files = true;             // -api по умолчанию выключает файлы

    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&](const char* def)->std::string {
            return (i + 1 < argc) ? std::string(argv[++i]) : std::string(def);
        };
        if      (a == "-words")      words_input = next("");
        else if (a == "-out")        out_base = next("results");
        else if (a == "-target")     { target_str = next(""); have_target = true; }
        else if (a == "-from")       from = strtoull(next("0").c_str(), nullptr, 10);
        else if (a == "-to")         to   = strtoull(next("0").c_str(), nullptr, 10);
        else if (a == "-limit")      limit = strtoull(next("0").c_str(), nullptr, 10);
        else if (a == "-no-eth")     want_eth = false;
        else if (a == "-api")        { api = next(""); have_api = true; }
        else if (a == "-api-token")  api_token = next("");
        else if (a == "-keep-files") want_files = true;
        else if (a == "-no-files")   want_files = false;
        else if (a == "-gpu-batch")  gpu_batch = (uint32_t)strtoul(next("1048576").c_str(), nullptr, 10);
        else if (a == "-nice")       nice_val = atoi(next("10").c_str());
        else if (a == "-workers")    { (void)next("0"); /* совместимость; на GPU не используется */ }
        else if (a == "-tpb")        tpb = atoi(next("256").c_str());
        else if (a == "-device")     device = atoi(next("0").c_str());
        else if (a == "-full")       want_full = true;
        // неизвестные флаги молча пропускаем
    }
    if (gpu_batch < 1) gpu_batch = 1;

    // -target требует ETH (сверка по нему), как в CPU.
    if (have_target) want_eth = true;
    // -api => файлы не нужны по умолчанию; -keep-files возвращает запись.
    if (have_api) want_files = false;

    // Низкий приоритет по умолчанию (Unix).
#if defined(__unix__) || defined(__APPLE__)
    setpriority(PRIO_PROCESS, 0, nice_val);
#endif

    // Ввод 11 слов из stdin, если -words пуст (как в CPU).
    if (words_input.empty()) {
        fprintf(stderr, "Введите 11 слов: ");
        char line[1024];
        if (fgets(line, sizeof(line), stdin)) words_input = line;
    }

    std::vector<std::string> words;
    { std::string cur; for (char c : words_input) {
        if (isspace((unsigned char)c)) { if (!cur.empty()) { words.push_back(cur); cur.clear(); } }
        else cur += (char)tolower(c);
      } if (!cur.empty()) words.push_back(cur); }
    if (words.size() != 11) {
        fprintf(stderr, "❌ Нужно ровно 11 слов, получено %zu\n", words.size());
        return 1;
    }
    uint16_t words11[11];
    for (int i = 0; i < 11; i++) {
        int idx = monica::word_index(words[i]);
        if (idx < 0) { fprintf(stderr, "❌ Слово не из BIP39: %s\n", words[i].c_str()); return 1; }
        words11[i] = (uint16_t)idx;
    }

    int mode = have_target ? MODE_TARGET : MODE_FULL;   // без -target всегда перебор (как CPU)
    (void)want_full;
    uint8_t target20[20] = {0};
    if (have_target && !parse_eth_target(target_str, target20)) {
        fprintf(stderr, "❌ Некорректный ETH-адрес target: %s\n", target_str.c_str());
        return 1;
    }

    uint64_t range_hi_known = to;
    fprintf(stderr, "ℹ️ GPU | nice: %d | диапазон: [%llu, %s) | api: %s | файлы: %s\n",
            nice_val, (unsigned long long)from,
            to > 0 ? std::to_string(range_hi_known).c_str() : "∞",
            have_api ? api.c_str() : "нет",
            (mode == MODE_TARGET || want_files) ? "да" : "нет");

    // Устройство.
    CUDA_OK(cudaSetDevice(device));
    int uperr = monica_upload_wordlist(BIP39_WORDS, BIP39_WORD_LEN);
    if (uperr != 0) { fprintf(stderr, "❌ upload wordlist: CUDA %d\n", uperr); return 1; }

    char outdir[512];
    snprintf(outdir, sizeof(outdir), "%s/%ld", out_base.c_str(), (long)time(nullptr));
    // Каталог создаём только если будут файлы (target всегда пишет found.txt).
    if (mode == MODE_TARGET || want_files) {
        std::string mk = std::string("mkdir -p '") + outdir + "'"; int rc = system(mk.c_str()); (void)rc;
    }

    // Выходные файлы — по логике writer-потока CPU.
    FILE* found_f = nullptr;    // -target
    FILE* wallets_f = nullptr;  // full && want_files
    FILE* addr_f = nullptr;     // full && want_files && !api
    if (mode == MODE_TARGET) {
        char path[600]; snprintf(path, sizeof(path), "%s/found.txt", outdir); found_f = fopen(path, "w");
    } else if (want_files) {
        char path[600]; snprintf(path, sizeof(path), "%s/wallets.txt", outdir); wallets_f = fopen(path, "w");
        if (!have_api) { char p2[600]; snprintf(p2, sizeof(p2), "%s/addresses.txt", outdir); addr_f = fopen(p2, "w"); }
    }

    std::vector<WalletRec> api_buf;

    // Device-буферы.
    uint16_t* d_indices = nullptr;
    CUDA_OK(cudaMalloc(&d_indices, (size_t)gpu_batch * 12 * sizeof(uint16_t)));
    const uint32_t FOUND_CAP = 4096;
    uint32_t* d_found_count = nullptr; uint32_t* d_found_idx = nullptr;
    char *d_legacy=nullptr,*d_nested=nullptr,*d_native=nullptr,*d_eth=nullptr; uint8_t* d_valid=nullptr;
    if (mode == MODE_TARGET) {
        CUDA_OK(cudaMalloc(&d_found_count, sizeof(uint32_t)));
        CUDA_OK(cudaMalloc(&d_found_idx, FOUND_CAP * sizeof(uint32_t)));
    } else {
        CUDA_OK(cudaMalloc(&d_legacy, (size_t)gpu_batch * SLOT_LEGACY));
        CUDA_OK(cudaMalloc(&d_nested, (size_t)gpu_batch * SLOT_NESTED));
        CUDA_OK(cudaMalloc(&d_native, (size_t)gpu_batch * SLOT_NATIVE));
        CUDA_OK(cudaMalloc(&d_eth,    (size_t)gpu_batch * SLOT_ETH));
        CUDA_OK(cudaMalloc(&d_valid,  (size_t)gpu_batch));
    }

    std::vector<uint16_t> hbatch; hbatch.reserve((size_t)gpu_batch * 12);
    std::vector<char> h_legacy, h_nested, h_native, h_eth; std::vector<uint8_t> h_valid;
    std::vector<uint32_t> h_found_idx(FOUND_CAP);

    uint64_t total_candidates = 0, total_valid = 0, total_matches = 0;
    time_t t0 = time(nullptr);

    auto run_batch = [&](uint32_t count) {
        if (count == 0) return;
        CUDA_OK(cudaMemcpy(d_indices, hbatch.data(), (size_t)count * 12 * sizeof(uint16_t), cudaMemcpyHostToDevice));
        KernelParams prm; memset(&prm, 0, sizeof(prm));
        prm.indices = d_indices; prm.n = count; prm.mode = mode; prm.want_eth = want_eth ? 1 : 0;
        memcpy(prm.target20, target20, 20);
        if (mode == MODE_TARGET) {
            CUDA_OK(cudaMemset(d_found_count, 0, sizeof(uint32_t)));
            prm.found_count = d_found_count; prm.found_idx = d_found_idx; prm.found_cap = FOUND_CAP;
        } else {
            prm.out_legacy=d_legacy; prm.out_nested=d_nested; prm.out_native=d_native; prm.out_eth=d_eth; prm.out_valid=d_valid;
        }
        int lerr = monica_launch(&prm, tpb);
        if (lerr != 0) { fprintf(stderr, "❌ launch: CUDA %d\n", lerr); exit(1); }
        CUDA_OK(cudaDeviceSynchronize());

        if (mode == MODE_TARGET) {
            uint32_t fc = 0;
            CUDA_OK(cudaMemcpy(&fc, d_found_count, sizeof(uint32_t), cudaMemcpyDeviceToHost));
            if (fc > FOUND_CAP) fc = FOUND_CAP;
            if (fc > 0) {
                CUDA_OK(cudaMemcpy(h_found_idx.data(), d_found_idx, fc * sizeof(uint32_t), cudaMemcpyDeviceToHost));
                for (uint32_t k = 0; k < fc; k++) {
                    uint32_t tid = h_found_idx[k];
                    std::string phrase;
                    for (int w = 0; w < 12; w++) { if (w) phrase += ' '; phrase += monica::word_at(hbatch[(size_t)tid*12 + w]); }
                    if (found_f) {
                        fprintf(found_f, "%s (%s)\n", phrase.c_str(), target_str.c_str());
                        fflush(found_f);
                    }
                    total_matches++;
                    fprintf(stderr, "\n🎯 НАЙДЕНО: %s\n", phrase.c_str());
                }
            }
        } else {
            h_legacy.resize((size_t)count*SLOT_LEGACY); h_nested.resize((size_t)count*SLOT_NESTED);
            h_native.resize((size_t)count*SLOT_NATIVE); h_eth.resize((size_t)count*SLOT_ETH); h_valid.resize(count);
            CUDA_OK(cudaMemcpy(h_legacy.data(), d_legacy, (size_t)count*SLOT_LEGACY, cudaMemcpyDeviceToHost));
            CUDA_OK(cudaMemcpy(h_nested.data(), d_nested, (size_t)count*SLOT_NESTED, cudaMemcpyDeviceToHost));
            CUDA_OK(cudaMemcpy(h_native.data(), d_native, (size_t)count*SLOT_NATIVE, cudaMemcpyDeviceToHost));
            CUDA_OK(cudaMemcpy(h_eth.data(),    d_eth,    (size_t)count*SLOT_ETH,    cudaMemcpyDeviceToHost));
            CUDA_OK(cudaMemcpy(h_valid.data(),  d_valid,  count,                     cudaMemcpyDeviceToHost));
            for (uint32_t t = 0; t < count; t++) {
                if (!h_valid[t]) continue;
                total_valid++;
                const char* L = &h_legacy[(size_t)t*SLOT_LEGACY];
                const char* S = &h_nested[(size_t)t*SLOT_NESTED];
                const char* N = &h_native[(size_t)t*SLOT_NATIVE];
                const char* E = &h_eth[(size_t)t*SLOT_ETH];
                bool has_eth = (E[0] != '\0');

                std::string phrase;
                for (int w = 0; w < 12; w++) { if (w) phrase += ' '; phrase += monica::word_at(hbatch[(size_t)t*12 + w]); }
                if (wallets_f) {
                    if (has_eth) fprintf(wallets_f, "%s;%s;%s;%s;%s\n", phrase.c_str(), L, S, N, E);
                    else         fprintf(wallets_f, "%s;%s;%s;%s\n",    phrase.c_str(), L, S, N);
                }
                if (addr_f) {
                    if (has_eth) fprintf(addr_f, "%s\n%s\n%s\n%s\n", L, S, N, E);
                    else         fprintf(addr_f, "%s\n%s\n%s\n", L, S, N);
                }
                if (have_api) {
                    WalletRec r;
                    r.phrase = std::move(phrase);
                    r.legacy = L; r.nested = S; r.native = N;
                    if (has_eth) r.eth = E;
                    api_buf.push_back(std::move(r));
                }
            }
        }
        total_candidates += count;
        double el = difftime(time(nullptr), t0); if (el < 1) el = 1;
        fprintf(stderr, "\r⏳ кандидатов: %llu | валидных: %llu | совпадений: %llu | %.0f канд/с   ",
                (unsigned long long)total_candidates, (unsigned long long)total_valid,
                (unsigned long long)total_matches, (double)total_candidates / el);
    };

    uint32_t in_batch = 0;
    monica::enumerate(words11, from, to, limit, [&](const uint16_t idx12[12]) -> bool {
        for (int w = 0; w < 12; w++) hbatch.push_back(idx12[w]);
        if (++in_batch == gpu_batch) { run_batch(in_batch); hbatch.clear(); in_batch = 0; }
        return true;
    });
    if (in_batch > 0) { run_batch(in_batch); hbatch.clear(); }

    if (have_api && !api_buf.empty()) post_wallets(api, api_token, api_buf);

    // Итоги в STDOUT. ВАЖНО: строку «Средняя скорость: N перест/с» парсит agent.sh
    // (регэкспом) и шлёт в heartbeat центра — от неё зависит колонка «Скорость» в панели.
    // Считаем в ПЕРЕСТАНОВКАХ/с (кандидаты ÷ 128), чтобы число было сопоставимо с CPU-воркерами.
    double elapsed = difftime(time(nullptr), t0); if (elapsed < 0.001) elapsed = 0.001;
    uint64_t perms = total_candidates / 128;            // каждая перестановка = 128 кандидатов
    double perms_per_sec = (double)perms / elapsed;

    fprintf(stderr, "\n\n✅ Готово\n");
    printf("Перестановок: %llu\n", (unsigned long long)perms);
    printf("Кандидатов: %llu\n", (unsigned long long)total_candidates);
    if (mode == MODE_TARGET) {
        printf("Совпадений: %llu\n", (unsigned long long)total_matches);
    } else {
        printf("Валидных фраз: %llu\n", (unsigned long long)total_valid);
        if (have_api) printf("Отправлено в API: %s (%zu групп)\n", api.c_str(), api_buf.size());
    }
    printf("Время: %.1fс\n", elapsed);
    printf("Средняя скорость: %.0f перест/с\n", perms_per_sec);
    if (mode == MODE_TARGET || want_files) printf("Результаты: %s\n", outdir);
    else                                   printf("Результаты: (файлы не сохранялись)\n");

    if (found_f) fclose(found_f);
    if (wallets_f) fclose(wallets_f);
    if (addr_f) fclose(addr_f);
    cudaFree(d_indices);
    if (d_found_count) cudaFree(d_found_count);
    if (d_found_idx) cudaFree(d_found_idx);
    if (d_legacy) cudaFree(d_legacy);
    if (d_nested) cudaFree(d_nested);
    if (d_native) cudaFree(d_native);
    if (d_eth) cudaFree(d_eth);
    if (d_valid) cudaFree(d_valid);
    return 0;
}