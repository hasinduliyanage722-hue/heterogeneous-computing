# Heterogeneous Computing: Intelligent CPU, GPU and FPGA Workload Scheduling

A benchmark-driven hardware/software co-design project for signed integer matrix multiplication. The system selects and executes CPU, CUDA GPU or simulated FPGA backends using measured performance profiles and workload constraints. A separate batch runtime experiment explores the cost of repeated backend initialization.

**Version 1.0 — research/engineering prototype.** CPU and GPU execute on physical hardware; FPGA execution uses Verilator RTL simulation. Vivado implementation reports provide resource and constrained-path timing evidence, not measurements from a physical FPGA board.

## Highlights

- Four CPU implementations evaluated: compiler-optimized AVX2 baseline, explicit SIMD, and OpenMP/SIMD with 6 or 12 requested threads.
- Naive and shared-memory tiled CUDA kernels on an NVIDIA GeForce GTX 1660 Ti.
- Custom 4 × 4 systolic array (16 processing elements), signed INT8 inputs, INT32 accumulation, AXI4-Lite control and AXI4-Stream data interfaces.
- DSP-based FPGA implementation: 91.7% fewer LUTs in the optimized core than the LUT-based baseline.
- 87 performance profiles; four workload policies; automatic dispatch with full-matrix verification.
- 65/65 comparative dispatches and 390/390 batch experiment jobs passed; up to **5.35×** reduction in amortized process time versus launching a separate binary process per job.

## System architecture

```mermaid
flowchart TD
    A[Input matrices A and B / workload policy] --> S[Profile-based scheduler v3]
    P[(87 benchmark profiles)] --> S
    S --> D[Unified text-file dispatch interface]
    D --> C[CPU: C++ / AVX2 / OpenMP]
    D --> G[GPU: CUDA naive or tiled]
    D --> F[FPGA: Verilator RTL simulation]
    C --> V[Compare every element with CPU reference]
    G --> V
    F --> V
    V --> R[Verified matrix C]
```

The separate binary batch harness uses the same computing algorithms. It reuses a CPU process/OpenMP runtime, CUDA context and device allocations, or Verilator model for multiple jobs of the same size. It is **not** integrated into the automatic v3 scheduler; the scheduler continues to use the original profiles.

## Hardware design

```mermaid
flowchart LR
    H[Host tiling and partial sum accumulation] -->|Input stream| A[AXI4-Stream adapter]
    H -->|Start and status| L[AXI4-Lite control]
    L --> M[Matrix accelerator controller]
    A --> M
    M --> S[4 × 4 systolic array: 16 MAC processing elements]
    S --> A
    A -->|Output stream| H
```

Each processing element multiplies signed 8-bit operands and accumulates into a signed 32-bit result. The host pads edge tiles, dispatches 4 × 4 multiplications, and accumulates partial results for larger square matrices. The tested FPGA host supports sizes 1–128; the array itself is 4 × 4. The AXI transaction count in the current tiling implementation is `ceil(N/4)^3`, with 45 measured simulation cycles per transaction under the tested conditions.

### FPGA implementation results

Target: Artix-7 XC7A200T, FBG676, speed grade -2; clock constraint 100 MHz. Routed implementation results:

| Design | LUTs | Registers | DSPs |
|---|---:|---:|---:|
| LUT-based core | 1,669 | 978 | 0 |
| DSP-based core | 138 | 338 | 16 |
| AXI-integrated DSP design | 478 | 1,136 | 16 |

The DSP-based core uses 16 of 740 available DSPs (2.16%). The 91.7% LUT reduction compares the two **core** designs, not the core with the AXI-integrated design. Routed worst setup slack is +2.932 ns for the DSP core and +1.834 ns for the AXI-integrated design; worst hold slack is +0.150 ns and +0.098 ns, respectively. These results apply to constrained paths. External I/O delay constraints were not fully specified, so board-level timing is not validated.

See [`benchmarks/fpga_dsp_optimized/`](benchmarks/fpga_dsp_optimized/), [`benchmarks/fpga_lut_baseline/`](benchmarks/fpga_lut_baseline/) and [`benchmarks/fpga_axi/`](benchmarks/fpga_axi/) for implementation reports.

## Scheduling policies

| Policy | Eligibility and selection |
|---|---|
| `latency` (default) | Lowest recorded measured CPU/GPU profile at the exact size. |
| `simulation` | Allows FPGA cycle-derived estimates in an exploratory comparison. |
| `streaming` | Native 4 × 4 FPGA-local scenario, selected on data-placement grounds. |
| `offload` | Excludes CPU compute profiles and compares GPU with eligible FPGA estimates. |

Example decisions: CPU at 16 × 16, tiled GPU at 512 × 512, simulated FPGA for 4 × 4 streaming and 16 × 16 offload, GPU for 128 × 128 offload. Offload and streaming are modeled operating conditions; Verilator consumes host CPU resources. No live CPU-load detection or predictive ML is implemented.

## Experimental results

### Original performance profiles

56 CPU profiles, 20 GPU profiles and 11 FPGA profiles. CPU/GPU values below are the lowest recorded median for that size (CPU computation; GPU transfer plus computation). FPGA values, where available, are 100 MHz AXI cycle estimates excluding host tiling/accumulation and physical communication overhead. They are not equivalent end-to-end measurements.

![Original CPU and GPU benchmark profiles](documentation/profile_latency.png)

| N | Best CPU (ms) | Best GPU (ms) | FPGA AXI estimate (ms) |
|---:|---:|---:|---:|
| 16 | 0.00080 | 0.15295 | 0.02880 |
| 128 | 0.08465 | 0.18875 | 14.74560 |
| 256 | 0.60285 | 0.31975 | — |
| 512 | 5.43715 | 1.13895 | — |
| 1024 | 37.35795 | 6.31675 | — |

At 512 × 512, the original GPU benchmark was 4.77× faster than the best CPU benchmark. The measured crossover lies between tested sizes 128 and 256; the exact crossover was not established. A zero timer reading for N=1 was below timer resolution, not zero execution cost.

### Integrated runtime

Five repeated scheduler scenarios (25/25 dispatches passed) and a separate 65-dispatch comparison (all passed). Median backend process wall times include startup, text I/O and full reference verification. They exclude scheduler-side input generation and selection.

![Integrated backend process latency](documentation/process_latency.png)

| N | CPU (ms) | GPU (ms) | FPGA simulation (ms) |
|---:|---:|---:|---:|
| 4 | 7.626 | 291.272 | 10.698 |
| 16 | 7.509 | 268.750 | 10.038 |
| 128 | 14.993 | 267.827 | 478.692 |
| 256 | 55.534 | 388.539 | — |
| 512 | 265.473 | 513.622 | — |

For the common-size mix [4,16,128], sums of median process times were 30.127 ms (always CPU), 827.850 ms (always GPU), 499.427 ms (always FPGA simulation) and 30.127 ms (latency policy). These are modeled totals, not directly timed sequences. The scheduler tied always-CPU for this mix, and CPU had the lowest process latency at every tested size. Faster GPU computation does not necessarily translate into faster full application execution.

### Batch runtime experiment

Both cold and batch modes use binary files and validate all outputs outside timed execution. Cold mode launches one process per job; batch mode launches one process for five independent jobs of equal size. The comparison uses three trials per configuration and the median of amortized process times. All 390 jobs passed (150 CPU, 150 GPU, 90 simulated FPGA; reference generation excluded).

![Batch runtime speedups](documentation/batch_speedup.png)

| N | CPU speedup | GPU speedup | FPGA simulation speedup |
|---:|---:|---:|---:|
| 4 | 5.35× | 4.84× | 4.14× |
| 16 | 5.27× | 5.11× | 2.97× |
| 128 | 4.54× | 5.06× | 1.03× |
| 256 | 4.15× | 4.99× | — |
| 512 | 1.84× | 4.81× | — |

Every tested configuration improved in median amortized process time. The 512 × 512 GPU experiment improved from 235.3101 to 48.9279 ms/job; it still incurred substantial startup cost, and the CPU remained faster at 7.9272 ms/job. These are batch backend improvements, not scheduler-wide speedups. The batch timing boundary differs from the earlier text-dispatch evaluation, so direct speedup claims between those experiments would be misleading.

Raw data: [`benchmarks/performance_profiles.csv`](benchmarks/performance_profiles.csv), [`benchmarks/system/all_backend_dispatch_summary.csv`](benchmarks/system/all_backend_dispatch_summary.csv), [`benchmarks/system/all_backend_policy_choices.csv`](benchmarks/system/all_backend_policy_choices.csv), [`benchmarks/system/batch_runtime_summary.csv`](benchmarks/system/batch_runtime_summary.csv). Raw repetitions are also retained in the benchmark directory.

## Reproduce the system

Tested environment: Ubuntu under WSL on Windows, NVIDIA GTX 1660 Ti (compute capability 7.5), CUDA 12.4, GCC/G++ with AVX2/OpenMP and G++ 13 for NVCC, Verilator 5.032, Python 3 (3.9+ for `randbytes` in the batch evaluator), GNU Make and Bash. Vivado is used separately for FPGA implementation reports. A physical FPGA is not required for the simulation. The build scripts target `sm_75` and `g++-13`; adjust these for other CUDA environments.

From the repository root:

```bash
# Build and run the original unified dispatchers
bash runtime/build_backends.sh
python3 runtime/scheduler_v3.py build
python3 runtime/scheduler_v3.py run 16
python3 runtime/scheduler_v3.py run 512
python3 runtime/scheduler_v3.py run 4 --policy streaming
python3 runtime/scheduler_v3.py run 16 --policy offload
python3 runtime/scheduler_v3.py run 128 --policy offload
```

The `build` subcommand reconstructs the performance database from saved benchmark logs; it does not rerun hardware benchmarks. These historical profiles describe the original test machine, not necessarily a different computer.

A custom input file contains N, then N rows of A followed by N rows of B, with signed values from -128 to 127. For example, create `input.txt`:

```text
4
1 0 0 0
0 1 0 0
0 0 1 0
0 0 0 1
1 2 3 4
5 6 7 8
9 10 11 12
13 14 15 16
```

```bash
python3 runtime/scheduler_v3.py run 4 --input input.txt --output result.txt
```

The output contains N and N rows of the verified result (B in this identity-matrix example). Without custom input, a reproducible random workload is generated; default result files appear in `runtime/results/`.

Reproduce system and batch experiments (these commands overwrite corresponding benchmark CSVs; preserve a copy if keeping original measurements):

```bash
python3 runtime/evaluate_runtime_all.py
bash runtime/build_batch_backends.sh
python3 runtime/evaluate_batch.py
```

The batch evaluator uses the implementation choices saved in `all_backend_dispatch_summary.csv`. Its default experiment is five jobs, three trials, all supported backends and sizes 4, 16, 128, 256 and 512.

## Repository layout

```text
rtl/            SystemVerilog accelerator and AXI interfaces
software/cpu/   CPU algorithms, benchmark, dispatch and batch executables (source)
software/gpu/   CUDA algorithms, benchmark, dispatch and batch executables (source)
software/fpga/  Verilator host, tiling, dispatch and batch executables (source)
software/common/ Shared text and binary matrix interfaces
runtime/        Scheduler versions, build and evaluation scripts
benchmarks/     Raw measurements, summaries and Vivado reports
constraints/    FPGA constraints
synthesis/      FPGA synthesis scripts
verification/   RTL verification
tests/         Additional tests
documentation/ Performance figures
```

## Limitations and future work

- Physical FPGA deployment and board-level host/FPGA communication are not verified. Cycle-derived AXI latency is not a measured physical wall time; it excludes host overhead and physical communication, and batch cycle accounting excludes per-job reset/status overhead.
- Current FPGA host limit is 128 × 128; larger arrays and hardware-side accumulation/BRAM buffering are potential extensions.
- Scheduling is rule-based and restricted to recorded exact sizes and available profiles; it does not detect live resource utilization or hardware availability beyond checking the selected executable.
- Full process latency and original benchmark latency differ. The scheduler is not yet cost-aware at the full-application level; batch optimizations have not been integrated into its automatic dispatch path.
- Larger batches, longer-lived services and end-to-end mixed-workload timing are future experiments. No power/energy advantage is claimed from these tests.

