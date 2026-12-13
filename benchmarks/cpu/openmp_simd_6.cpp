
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

        

    // Matrix multiplication
int BLOCK = 32;
#pragma omp parallel for schedule(static)
for (int ii = 0; ii < N; ii += BLOCK) {
    for (int kk = 0; kk < N; kk += BLOCK) {
        for (int jj = 0; jj < N; jj += BLOCK) {

            for (int i = ii; i < std::min(ii + BLOCK, N); i++) {
                for (int k = kk; k < std::min(kk + BLOCK, N); k++) {
                    for (int j = jj; j < std::min(jj + BLOCK, N); j++) {

                        C[i*N+j] += A[i*N+k] * B[k*N+j];

                    } // j
                } // k
            } // i
        } // jj
    } // kk
} // ii

    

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
