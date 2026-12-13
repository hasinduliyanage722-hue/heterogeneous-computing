#include <iostream>
#include <vector>
#include <chrono>
#include <cstdint>

int main() {

    int N = 512;

    std::vector<int8_t> A(N * N, 2);
    std::vector<int8_t> B(N * N, 3);
    std::vector<int32_t> C(N * N, 0);

    auto start = std::chrono::steady_clock::now();

    // Matrix multiplication
    for (int i = 0; i < N; i++) {
    for (int k = 0; k < N; k++) {
        for (int j = 0; j < N; j++) {

            C[i*N+j] += A[i*N+k] * B[k*N+j];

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