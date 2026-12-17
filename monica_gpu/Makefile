# Makefile — сборка monica_gpu на GPU-боксе (Linux + NVIDIA + CUDA toolkit).
# На Маке без nvcc собирается только host-часть валидации (цель host_selftest).
#
#   make wordlist      — сгенерировать src/host/wordlist_data.h из wordlist.txt
#   make host_selftest — хост-проверка генератора кандидатов (работает и на Маке)
#   make kat           — device KAT (нужен nvcc и вендорный secp256k1)
#   make monica_gpu    — основной бинарь (нужен nvcc и вендорный secp256k1)
#   make all           — monica_gpu + kat + host_selftest
#
# Вендорный secp256k1: положить secp256k1_vendor.cu в src/kernels/secp256k1/
# по контракту из VENDOR.md (функция vendor_secp256k1_pubkey). Путь можно
# переопределить: make SECP_VENDOR=path/to/vendor.cu

NVCC      ?= nvcc
CXX       ?= c++
# sm_89 = RTX 4090 (Ada). Поменять под свою карту при необходимости.
GPU_ARCH  ?= sm_89
# -rdc=true: релокируемый device-код + device-линковка, нужен т.к.
# vendor_secp256k1_pubkey определён в отдельном .cu и вызывается из ядра.
NVCCFLAGS ?= -O3 -std=c++17 -arch=$(GPU_ARCH) -rdc=true -Iinclude -Isrc/host --expt-relaxed-constexpr
CXXFLAGS  ?= -O2 -std=c++17 -Isrc/host

SECP_VENDOR ?= src/kernels/secp256k1/secp256k1_vendor.cu

.PHONY: all wordlist host_selftest clean check-vendor

all: monica_gpu kat host_selftest

wordlist:
	python3 tools/gen_wordlist.py wordlist.txt src/host/wordlist_data.h

check-vendor:
	@test -f "$(SECP_VENDOR)" || { \
	  echo "❌ Нет вендорного secp256k1: $(SECP_VENDOR)"; \
	  echo "   См. src/kernels/secp256k1/VENDOR.md — скопировать EC-кернел из"; \
	  echo "   VanitySearch/BitCrack и реализовать vendor_secp256k1_pubkey()."; \
	  exit 1; }

monica_gpu: check-vendor src/host/main.cu src/kernels/candidate_kernel.cu $(SECP_VENDOR)
	$(NVCC) $(NVCCFLAGS) src/host/main.cu src/kernels/candidate_kernel.cu $(SECP_VENDOR) -o monica_gpu

kat: check-vendor src/validate/kat_device.cu $(SECP_VENDOR)
	$(NVCC) $(NVCCFLAGS) src/validate/kat_device.cu $(SECP_VENDOR) -o src/validate/kat

# Хост-only: НЕ требует CUDA, собирается на Маке.
host_selftest: src/validate/host_selftest.cpp src/host/permute.hpp src/host/wordlist_data.h
	$(CXX) $(CXXFLAGS) src/validate/host_selftest.cpp -o src/validate/host_selftest

clean:
	rm -f monica_gpu src/validate/kat src/validate/host_selftest
