#include <iostream>
#include <vector>

int main() {

    int N = 2;

    std::vector<int> A = {1, 2, 3, 4};
    std::vector<int> B = {5, 6, 7, 8};
    std::vector<int> C(N * N, 0);

    // Matrix multiplication
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < N; j++) {
            for (int k = 0; k < N; k++) {

                C[i*N+j] += A[i*N+k] * B[k*N+j];

            }
        }
    }

    // Print result
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < N; j++) {

            std::cout << C[i*N+j] << " ";

        }
        std::cout << "\n";
    }

    return 0;
}