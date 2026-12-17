# CMakeLists.txt — альтернатива Makefile для сборки monica_gpu на GPU-боксе.
#   mkdir build && cd build
#   cmake -DCMAKE_CUDA_ARCHITECTURES=89 ..   # 89 = RTX 4090 (Ada)
#   cmake --build . -j
#
# Вендорный secp256k1 (см. src/kernels/secp256k1/VENDOR.md) должен лежать в
# src/kernels/secp256k1/secp256k1_vendor.cu или задаваться -DSECP_VENDOR=path.
cmake_minimum_required(VERSION 3.18)
project(monica_gpu LANGUAGES CXX CUDA)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CUDA_STANDARD 17)
if(NOT CMAKE_CUDA_ARCHITECTURES)
  set(CMAKE_CUDA_ARCHITECTURES 89)  # RTX 4090
endif()

include_directories(${CMAKE_SOURCE_DIR}/include ${CMAKE_SOURCE_DIR}/src/host)

set(SECP_VENDOR "${CMAKE_SOURCE_DIR}/src/kernels/secp256k1/secp256k1_vendor.cu"
    CACHE FILEPATH "Вендорный secp256k1 GPU-кернел (VENDOR.md)")

if(NOT EXISTS ${SECP_VENDOR})
  message(WARNING
    "Не найден вендорный secp256k1: ${SECP_VENDOR}\n"
    "Скопируйте EC-кернел из VanitySearch/BitCrack и реализуйте "
    "vendor_secp256k1_pubkey() — см. src/kernels/secp256k1/VENDOR.md.\n"
    "Цели monica_gpu и kat без него не слинкуются.")
endif()

# Основной бинарь.
add_executable(monica_gpu
  src/host/main.cu
  src/kernels/candidate_kernel.cu
  ${SECP_VENDOR})
set_target_properties(monica_gpu PROPERTIES CUDA_SEPARABLE_COMPILATION ON)

# Device KAT.
add_executable(kat
  src/validate/kat_device.cu
  ${SECP_VENDOR})
set_target_properties(kat PROPERTIES CUDA_SEPARABLE_COMPILATION ON)

# Хост-only self-test (без CUDA).
add_executable(host_selftest src/validate/host_selftest.cpp)
