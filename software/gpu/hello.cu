#include <cstdio>
#include <cuda_runtime.h>

__global__ void helloGPU()
{
    printf("Hello from GPU thread %d\n", threadIdx.x);
}

int main()
{
    printf("Hello from CPU\n");

    helloGPU<<<1, 8>>>();

    cudaError_t error = cudaDeviceSynchronize();

    if (error != cudaSuccess)
    {
        printf("CUDA Error: %s\n", cudaGetErrorString(error));
        return 1;
    }

    printf("GPU execution completed successfully\n");

    return 0;
}
