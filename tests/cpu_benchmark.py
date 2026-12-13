from pathlib import Path
import subprocess
import os
import csv

ROOT = Path(__file__).resolve().parents[1]

BUILD = ROOT / "benchmarks" / "cpu"
BUILD.mkdir(parents=True, exist_ok=True)

variants = [
    ("baseline", "baseline.cpp", [], 1),

    ("baseline_avx2", "baseline.cpp",
     ["-mavx2"], 1),


    ("blocked", "blocked.cpp", [], 1),

    ("blocked_avx2", "blocked.cpp",
     ["-mavx2"], 1),

    ("openmp_6", "openmp.cpp",
     ["-fopenmp"], 6),

    ("openmp_simd_6", "openmp_simd.cpp",
     ["-mavx2", "-fopenmp"], 6),

    ("explicit_simd", "simd.cpp",
     ["-mavx2"], 1),

    ("parallel_simd_6", "parallel_simd.cpp",
     ["-mavx2", "-fopenmp"], 6),

    ("parallel_simd_12", "parallel_simd.cpp",
     ["-mavx2", "-fopenmp"], 12),
]

template = r"""
#include <iostream>
#include <vector>
#include <chrono>
#include <cstdint>
#include <algorithm>
#include <random>
#include <cstdlib>
#include <immintrin.h>
#include <omp.h>

int main(int argc, char* argv[]) {

    int N = std::atoi(argv[1]);
    int RUNS = std::atoi(argv[2]);

    std::vector<int8_t> A(N*N);
    std::vector<int8_t> B(N*N);
    std::vector<int32_t> C(N*N, 0);
    std::vector<int32_t> reference(N*N, 0);

    std::mt19937 rng(42);
    std::uniform_int_distribution<int> dist(-128, 127);

    for (int i = 0; i < N*N; i++) {
        A[i] = dist(rng);
        B[i] = dist(rng);
    }

    // Independent reference calculation
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < N; j++) {

            int64_t sum = 0;

            for (int k = 0; k < N; k++) {
                sum += A[i*N+k] * B[k*N+j];
            }

            reference[i*N+j] = sum;
        }
    }

    auto compute = [&]() {

        KERNEL_PLACEHOLDER

    };

    // Warm-up
    compute();

    if (C != reference)
        return 1;

    std::vector<double> times;

    for (int run = 0; run < RUNS; run++) {

        std::fill(C.begin(), C.end(), 0);

        auto start = std::chrono::steady_clock::now();

        compute();

        auto end = std::chrono::steady_clock::now();

        double elapsed =
            std::chrono::duration<double, std::milli>(
                end - start
            ).count();

        times.push_back(elapsed);

        if (C != reference)
            return 1;
    }

    std::sort(times.begin(), times.end());

    double median =
        (times[(RUNS-1)/2] + times[RUNS/2]) / 2.0;

    std::cout << median << "\n";

    return 0;
}
"""

results = []

for name, filename, flags, threads in variants:

    print(f"\n--- Testing {name} ---", flush=True)

    source = (
        ROOT / "software" / "cpu" / filename
    ).read_text()

    # Extract existing matrix multiplication code
    kernel = source.split(
        "auto start = std::chrono::steady_clock::now();",
        1
    )[1].split(
        "auto end = std::chrono::steady_clock::now();",
        1
    )[0]

    generated = template.replace(
        "KERNEL_PLACEHOLDER", kernel
    )

    cpp_file = BUILD / f"{name}.cpp"
    executable = BUILD / name

    cpp_file.write_text(generated)

    subprocess.run(
        ["g++", "-O3", *flags,
         str(cpp_file), "-o", str(executable)],
        check=True
    )

    env = os.environ.copy()
    env["OMP_NUM_THREADS"] = str(threads)
    env["OMP_DYNAMIC"] = "FALSE"

    for size in [1, 15, 16, 17, 33, 127,
                 128, 256, 512, 1024]:

        runs = 10 if size >= 128 else 1

        result = subprocess.run(
            [str(executable), str(size), str(runs)],
            capture_output=True,
            text=True,
            env=env
        )

        if result.returncode == 0:

            elapsed = float(result.stdout.strip())
            status = "PASS"

            print(
                f"{size} x {size}: "
                f"{elapsed:.6f} ms | PASS",
                flush=True
            )

        else:
            elapsed = ""
            status = "FAIL"

            print(f"{size} x {size}: FAIL")

        results.append([
            name, size, threads,
            runs, elapsed, status
        ])

csv_file = BUILD / "cpu_results.csv"

with csv_file.open("w", newline="") as file:

    writer = csv.writer(file)

    writer.writerow([
        "Implementation",
        "Matrix size",
        "Threads",
        "Runs",
        "Median time (ms)",
        "Correctness"
    ])

    writer.writerows(results)

print("\nBenchmark completed.")
print(f"Results saved to: {csv_file}")