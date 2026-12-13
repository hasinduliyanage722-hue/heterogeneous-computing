#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/batch
printf '\nBuilding CPU batch backend...\n'
g++ -std=c++17 -O3 -mavx2 -fopenmp software/cpu/cpu_batch.cpp -o build/batch/cpu_batch
if [[ "${1:-}" == "--cpu-only" ]]; then exit 0; fi
printf '\nBuilding CUDA batch backends...\n'
nvcc -std=c++17 -O3 -ccbin g++-13 -arch=sm_75 software/gpu/gpu_batch.cu -o build/batch/gpu_naive_batch
nvcc -std=c++17 -O3 -ccbin g++-13 -arch=sm_75 -DUSE_TILED software/gpu/gpu_batch.cu -o build/batch/gpu_tiled_batch
printf '\nBuilding FPGA simulation batch backend...\n'
verilator --cc --exe --build -Wno-fatal --top-module axi_matrix_accelerator --Mdir build/batch/fpga_obj_dir \
  rtl/processing_element.sv rtl/systolic_array.sv rtl/matrix_accelerator.sv rtl/axi_lite_slave.sv rtl/axi_stream_adapter.sv rtl/axi_matrix_accelerator.sv \
  "$PWD/software/fpga/fpga_batch.cpp"
printf '\nAll batch backends built.\n'
