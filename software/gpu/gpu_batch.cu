#define main original_gpu_benchmark_main
#ifdef USE_TILED
#include "tiled_benchmark.cu"
#else
#include "naive_benchmark.cu"
#endif
#undef main
#include "../common/batch_io.hpp"
int main(int argc,char** argv) {
    try {
        auto cfg=batch_args(argc,argv,2048); int n=cfg.n;
        size_t in=size_t(n)*n,out=in*sizeof(int32_t);
        int8_t *ad=nullptr,*bd=nullptr; int32_t *cd=nullptr;
        CUDA_CHECK(cudaMalloc(&ad,in)); CUDA_CHECK(cudaMalloc(&bd,in)); CUDA_CHECK(cudaMalloc(&cd,out));
        dim3 block(16,16),grid((n+15)/16,(n+15)/16);
        int rc=run_batch(cfg,[&](const std::vector<int8_t>& a,const std::vector<int8_t>& b,std::vector<int32_t>& c){
            auto start=std::chrono::steady_clock::now();
            CUDA_CHECK(cudaMemcpy(ad,a.data(),in,cudaMemcpyHostToDevice));
            CUDA_CHECK(cudaMemcpy(bd,b.data(),in,cudaMemcpyHostToDevice));
            matrixMultiply<<<grid,block>>>(ad,bd,cd,n);
            CUDA_CHECK(cudaGetLastError());
            CUDA_CHECK(cudaMemcpy(c.data(),cd,out,cudaMemcpyDeviceToHost));
            return BatchMetrics{std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count(),0};
        });
        CUDA_CHECK(cudaFree(ad)); CUDA_CHECK(cudaFree(bd)); CUDA_CHECK(cudaFree(cd));
        return rc;
    } catch(const std::exception& e) { std::cerr<<"ERROR: "<<e.what()<<'\n'; return 1; }
}
