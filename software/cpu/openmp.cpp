#include <iostream>
#include <vector>
#include <chrono>
#include <cstdint>
#include <algorithm>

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
                    for (int j = jj; j < std::min(jj + BLOCK, N); j++) {

                        C[i*N+j] += A[i*N+k] * B[k*N+j];

                    } // j
                } // k
            } // i
        } // jj
    } // kk
} // ii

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