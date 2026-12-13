#define main original_gpu_benchmark_main
#ifdef USE_TILED
#include "tiled_benchmark.cu"
#else
#include "naive_benchmark.cu"
#endif
#undef main
#include "../common/matrix_io.hpp"
int main(int argc,char** argv) {
    try {
        if(argc!=3) throw std::runtime_error("Usage: gpu_dispatch input output");
        auto w=read_workload(argv[1],2048); int n=w.n;
        std::vector<int32_t> c(n*n), expected(n*n);
        int8_t *a_dev=nullptr,*b_dev=nullptr; int32_t* c_dev=nullptr;
        size_t in=w.a.size()*sizeof(int8_t),out=c.size()*sizeof(int32_t);
        CUDA_CHECK(cudaMalloc(&a_dev,in)); CUDA_CHECK(cudaMalloc(&b_dev,in)); CUDA_CHECK(cudaMalloc(&c_dev,out));
        dim3 block(16,16),grid((n+15)/16,(n+15)/16);
        auto begin=std::chrono::steady_clock::now();
        CUDA_CHECK(cudaMemcpy(a_dev,w.a.data(),in,cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemcpy(b_dev,w.b.data(),in,cudaMemcpyHostToDevice));
        matrixMultiply<<<grid,block>>>(a_dev,b_dev,c_dev,n);
        CUDA_CHECK(cudaGetLastError());
        CUDA_CHECK(cudaMemcpy(c.data(),c_dev,out,cudaMemcpyDeviceToHost));
        auto end=std::chrono::steady_clock::now();
        CUDA_CHECK(cudaFree(a_dev)); CUDA_CHECK(cudaFree(b_dev)); CUDA_CHECK(cudaFree(c_dev));
        std::cout<<"GPU transfer + computation time (single run): "<<std::chrono::duration<double,std::milli>(end-begin).count()<<" ms\n";
        cpuReference(w.a,w.b,expected,n);
        save_verified(argv[2],n,c,expected); return 0;
    } catch(const std::exception& e) {std::cerr<<"ERROR: "<<e.what()<<'\n'; return 1;}
}
