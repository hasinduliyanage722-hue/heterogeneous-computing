#include <iostream>
#include <vector>
#include <chrono>
#include <cstdint>
#include <algorithm>
#include <immintrin.h>
#include <omp.h>
int main() {

    int N = 512;

    std::vector<int8_t> A(N * N, 2);
    std::vector<int8_t> B(N * N, 3);
    std::vector<int32_t> C(N * N, 0);

    auto start = std::chrono::steady_clock::now();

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

    auto end = std::chrono::steady_clock::now();

    double elapsed =
        std::chrono::duration<double, std::milli>(
            end - start
        ).count();

    // Verify all output elements
    bool correct = true;

    for (auto value : C) {
        if (value != N * 2 * 3) {
            correct = false;
            break;
        }
    }

    std::cout << "Matrix size: " << N
              << " x " << N << "\n";

    std::cout << "Execution time: "
              << elapsed << " ms\n";

    std::cout << "First result: " << C[0] << "\n";

    std::cout << "Correctness: "
              << (correct ? "PASS" : "FAIL") << "\n";

    return correct ? 0 : 1;
}