#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/runtime
printf '\nBuilding CPU dispatcher...\n'
g++ -std=c++17 -O3 -mavx2 -fopenmp software/cpu/cpu_dispatch.cpp -o build/runtime/cpu_dispatch
printf '\nBuilding CUDA dispatchers...\n'
nvcc -O3 -ccbin g++-13 -arch=sm_75 software/gpu/gpu_dispatch.cu -o build/runtime/gpu_naive_dispatch
nvcc -O3 -ccbin g++-13 -arch=sm_75 -DUSE_TILED software/gpu/gpu_dispatch.cu -o build/runtime/gpu_tiled_dispatch
printf '\nBuilding FPGA simulation dispatcher...\n'
verilator --cc --exe --build -Wno-fatal --top-module axi_matrix_accelerator --Mdir build/runtime/fpga_obj_dir \
  rtl/processing_element.sv rtl/systolic_array.sv rtl/matrix_accelerator.sv rtl/axi_lite_slave.sv rtl/axi_stream_adapter.sv rtl/axi_matrix_accelerator.sv \
  "$PWD/software/fpga/fpga_dispatch.cpp"
printf '\nAll dispatchers built.\n'
