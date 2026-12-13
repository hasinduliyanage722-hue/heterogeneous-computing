#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <random>
#include <string>
#include <vector>
#include <cuda_runtime.h>

#define CUDA_CHECK(call) do { \
    cudaError_t err = (call); \
    if (err != cudaSuccess) { \
        std::cerr << "CUDA error at line " << __LINE__ << ": " \
                  << cudaGetErrorString(err) << '\n'; \
        std::exit(EXIT_FAILURE); \
    } \
} while (0)

double median(std::vector<double> values) {
    std::sort(values.begin(), values.end());
    size_t n = values.size();
    return n % 2 ? values[n/2] : (values[n/2-1] + values[n/2])/2.0;
}

// One 16 x 16 output tile per block. All threads participate in barriers.
constexpr int TILE = 16;
__global__ void matrixMultiply(const int8_t* A, const int8_t* B,
                               int32_t* C, int N) {
    // Widen to INT32 in shared memory for straightforward 32-bit accesses.
    __shared__ int32_t tileA[TILE][TILE];
    __shared__ int32_t tileB[TILE][TILE];
    const int tx = threadIdx.x, ty = threadIdx.y;
    const int row = blockIdx.y * TILE + ty;
    const int col = blockIdx.x * TILE + tx;
    int32_t sum = 0;
    for (int base = 0; base < N; base += TILE) {
        // Zero-pad edge tiles; even out-of-range output threads must load/sync.
        tileA[ty][tx] = (row < N && base + tx < N)
            ? A[row*N + base + tx] : 0;
        tileB[ty][tx] = (base + ty < N && col < N)
            ? B[(base+ty)*N + col] : 0;
        __syncthreads();
        #pragma unroll
        for (int k = 0; k < TILE; ++k)
            sum += tileA[ty][k] * tileB[k][tx];
        // Prevent the next tile from overwriting data still being read.
        __syncthreads();
    }
    if (row < N && col < N) C[row*N+col] = sum;
}

void cpuReference(const std::vector<int8_t>& A,
                  const std::vector<int8_t>& B,
                  std::vector<int32_t>& C, int N) {
    for (int i = 0; i < N; ++i)
        for (int j = 0; j < N; ++j) {
            int32_t sum = 0;
            for (int k = 0; k < N; ++k)
                sum += A[i*N+k] * B[k*N+j];
            C[i*N+j] = sum;
        }
}

int main(int argc, char** argv) {
    int N = 512;
    try {
        if (argc > 2) throw 1;
        if (argc == 2) {
            size_t pos = 0;
            N = std::stoi(argv[1], &pos);
            if (pos != std::string(argv[1]).size()) throw 1;
        }
        if (N < 1 || N > 2048) throw 1;
    } catch (...) {
        std::cerr << "Usage: tiled_benchmark [matrix_size 1-2048]\n";
        return 1;
    }
    const int BLOCK = TILE, RUNS = 20;
    std::vector<int8_t> A(N*N), B(N*N);
    std::vector<int32_t> C(N*N), reference(N*N);
    std::mt19937 rng(42);
    std::uniform_int_distribution<int> dist(-128, 127);
    for (int i = 0; i < N*N; ++i) {
        A[i] = dist(rng);
        B[i] = dist(rng);
    }
    cpuReference(A, B, reference, N);
    size_t inputBytes = A.size()*sizeof(int8_t);
    size_t outputBytes = C.size()*sizeof(int32_t);
    int8_t *d_A = nullptr, *d_B = nullptr;
    int32_t *d_C = nullptr;
    CUDA_CHECK(cudaMalloc(&d_A, inputBytes));
    CUDA_CHECK(cudaMalloc(&d_B, inputBytes));
    CUDA_CHECK(cudaMalloc(&d_C, outputBytes));
    dim3 block(BLOCK, BLOCK);
    dim3 grid((N+BLOCK-1)/BLOCK, (N+BLOCK-1)/BLOCK);
    cudaEvent_t start, stop;
    CUDA_CHECK(cudaEventCreate(&start));
    CUDA_CHECK(cudaEventCreate(&stop));
    auto upload = [&]() {
        CUDA_CHECK(cudaMemcpy(d_A, A.data(), inputBytes, cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemcpy(d_B, B.data(), inputBytes, cudaMemcpyHostToDevice));
    };
    // Warm up before recording timings.
    upload();
    matrixMultiply<<<grid, block>>>(d_A, d_B, d_C, N);
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaDeviceSynchronize());
    std::vector<double> kernelTimes, endToEndTimes;
    bool correct = true;
    for (int run = 0; run < RUNS; ++run) {
        auto begin = std::chrono::steady_clock::now();
        upload();
        CUDA_CHECK(cudaEventRecord(start));
        matrixMultiply<<<grid, block>>>(d_A, d_B, d_C, N);
        CUDA_CHECK(cudaGetLastError());
        CUDA_CHECK(cudaEventRecord(stop));
        CUDA_CHECK(cudaMemcpy(C.data(), d_C, outputBytes, cudaMemcpyDeviceToHost));
        auto end = std::chrono::steady_clock::now();
        float ms = 0;
        CUDA_CHECK(cudaEventElapsedTime(&ms, start, stop));
        kernelTimes.push_back(ms);
        endToEndTimes.push_back(std::chrono::duration<double, std::milli>(end-begin).count());
        // Validate every run outside the timed region.
        if (C != reference) correct = false;
    }
    std::cout << "Matrix size: " << N << " x " << N << '\n'
              << "Benchmark runs: " << RUNS << '\n'
              << "Median kernel time: " << median(kernelTimes) << " ms\n"
              << "Median end-to-end time: " << median(endToEndTimes) << " ms\n"
              << "GPU first result: " << C[0] << '\n'
              << "CPU first result: " << reference[0] << '\n'
              << "Correctness: " << (correct ? "PASS" : "FAIL") << '\n';
    CUDA_CHECK(cudaEventDestroy(start));
    CUDA_CHECK(cudaEventDestroy(stop));
    CUDA_CHECK(cudaFree(d_A));
    CUDA_CHECK(cudaFree(d_B));
    CUDA_CHECK(cudaFree(d_C));
    return correct ? 0 : 1;
}
