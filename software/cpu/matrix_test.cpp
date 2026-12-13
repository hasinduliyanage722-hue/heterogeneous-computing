#include <iostream>
#include <vector>

int main() {
    int rows = 2;
    int cols = 3;

    std::vector<int> A = {1, 2, 3, 4, 5, 6};

    for (int i = 0; i < rows; i++) {
        for (int j = 0; j < cols; j++) {

            std::cout << A[i * cols + j] << " ";

        }

        std::cout << "\n";
    }

    return 0;
}