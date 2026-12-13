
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

                    int j = jj;
                    int limit = std::min(jj + BLOCK, N);

                    __m256i a = _mm256_set1_epi32(A[i*N+k]);

                    for (; j + 8 <= limit; j += 8) {

                        __m128i b8 = _mm_loadl_epi64(
                            (const __m128i*)&B[k*N+j]);

                        __m256i b = _mm256_cvtepi8_epi32(b8);

                        __m256i c = _mm256_loadu_si256(
                            (const __m256i*)&C[i*N+j]);

                        __m256i product = _mm256_mullo_epi32(a, b);

                        c = _mm256_add_epi32(c, product);

                        _mm256_storeu_si256(
                            (__m256i*)&C[i*N+j], c);
                    }

                    for (; j < limit; j++) {
                        C[i*N+j] += A[i*N+k] * B[k*N+j];
                    }
                }
            }
        }
    }
}

    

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
