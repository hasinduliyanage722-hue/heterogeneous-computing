#include <iostream>
#include <vector>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cuda_runtime.h>

#define CUDA_CHECK(call)                                      \
do {                                                          \
    cudaError_t err = (call);                                 \
    if (err != cudaSuccess) {                                 \
        std::cerr << "CUDA error at line " << __LINE__        \
                  << ": " << cudaGetErrorString(err) << "\n"; \
        std::exit(EXIT_FAILURE);                              \
    }                                                         \
} while (0)

// GPU kernel
__global__ void matrixMultiply(
    const int8_t* A,
    const int8_t* B,
    int32_t* C,
    int N)
{
    int row = blockIdx.y * blockDim.y + threadIdx.y;
    int col = blockIdx.x * blockDim.x + threadIdx.x;

    if (row < N && col < N)
    {
        int32_t sum = 0;

        for (int k = 0; k < N; k++)
        {
            sum += A[row * N + k] * B[k * N + col];
        }

        C[row * N + col] = sum;
    }
}

int main()
{
    const int N = 512;
    const int BLOCK = 16;
    const int RUNS = 20;

    // CPU memory
    std::vector<int8_t> A(N * N, 2);
    std::vector<int8_t> B(N * N, 3);
    std::vector<int32_t> C(N * N, 0);

    size_t inputBytes = N * N * sizeof(int8_t);
    size_t outputBytes = N * N * sizeof(int32_t);

    // GPU memory pointers
    int8_t* d_A = nullptr;
    int8_t* d_B = nullptr;
    int32_t* d_C = nullptr;

    // Allocate GPU memory
    CUDA_CHECK(cudaMalloc(&d_A, inputBytes));
    CUDA_CHECK(cudaMalloc(&d_B, inputBytes));
    CUDA_CHECK(cudaMalloc(&d_C, outputBytes));

    // Thread organization
    dim3 block(BLOCK, BLOCK);

    dim3 grid(
        (N + BLOCK - 1) / BLOCK,
        (N + BLOCK - 1) / BLOCK
    );

    // GPU timing events
    cudaEvent_t start, stop;

    CUDA_CHECK(cudaEventCreate(&start));
    CUDA_CHECK(cudaEventCreate(&stop));

    // Warm-up
    CUDA_CHECK(cudaMemcpy(
        d_A, A.data(), inputBytes,
        cudaMemcpyHostToDevice));

    CUDA_CHECK(cudaMemcpy(
        d_B, B.data(), inputBytes,
        cudaMemcpyHostToDevice));

    matrixMultiply<<<grid, block>>>(d_A, d_B, d_C, N);

    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaDeviceSynchronize());

    double totalKernel = 0;
    double totalEndToEnd = 0;

    // Benchmark
    for (int run = 0; run < RUNS; run++)
    {
        auto cpuStart = std::chrono::steady_clock::now();

        // CPU to GPU
        CUDA_CHECK(cudaMemcpy(
            d_A, A.data(), inputBytes,
            cudaMemcpyHostToDevice));

        CUDA_CHECK(cudaMemcpy(
            d_B, B.data(), inputBytes,
            cudaMemcpyHostToDevice));

        // Kernel execution
        CUDA_CHECK(cudaEventRecord(start));

        matrixMultiply<<<grid, block>>>(
            d_A, d_B, d_C, N);

        CUDA_CHECK(cudaGetLastError());
        CUDA_CHECK(cudaEventRecord(stop));

        // GPU to CPU
        CUDA_CHECK(cudaMemcpy(
            C.data(), d_C, outputBytes,
            cudaMemcpyDeviceToHost));

        auto cpuEnd = std::chrono::steady_clock::now();

        float kernelTime = 0;

        CUDA_CHECK(cudaEventElapsedTime(
            &kernelTime, start, stop));

        double endToEnd =
            std::chrono::duration<double, std::milli>(
                cpuEnd - cpuStart
            ).count();

        totalKernel += kernelTime;
        totalEndToEnd += endToEnd;
    }

    // Verify every output element
    bool correct = true;

    for (auto value : C)
    {
        if (value != N * 2 * 3)
        {
            correct = false;
            break;
        }
    }

    double avgKernel = totalKernel / RUNS;
    double avgEndToEnd = totalEndToEnd / RUNS;

    // Print benchmark results
    std::cout << "Matrix size: "
              << N << " x " << N << "\n";

    std::cout << "Threads per block: "
              << BLOCK * BLOCK << "\n";

    std::cout << "Total blocks: "
              << grid.x * grid.y << "\n";

    std::cout << "Total threads: "
              << grid.x * grid.y * BLOCK * BLOCK
              << "\n";

    std::cout << "Benchmark runs: "
              << RUNS << "\n";

    std::cout << "Average kernel time: "
              << avgKernel << " ms\n";

    std::cout << "Average end-to-end time: "
              << avgEndToEnd << " ms\n";

    std::cout << "First result: "
              << C[0] << "\n";

    std::cout << "Correctness: "
              << (correct ? "PASS" : "FAIL") << "\n";

    // Release resources
    CUDA_CHECK(cudaEventDestroy(start));
    CUDA_CHECK(cudaEventDestroy(stop));

    CUDA_CHECK(cudaFree(d_A));
    CUDA_CHECK(cudaFree(d_B));
    CUDA_CHECK(cudaFree(d_C));

    return correct ? 0 : 1;
}
