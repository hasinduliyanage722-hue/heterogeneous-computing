#define main original_cpu_benchmark_main
#include "cpu_benchmark.cpp"
#undef main
#include "../common/matrix_io.hpp"
int main(int argc,char** argv) {
    try {
        if(argc!=4) throw std::runtime_error("Usage: cpu_dispatch implementation input output");
        std::string mode=argv[1]; auto w=read_workload(argv[2],2048);
        int threads=1;
        if(mode=="parallel_simd_6") threads=6;
        else if(mode=="parallel_simd_12") threads=12;
        else if(mode!="explicit_simd" && mode!="baseline_avx2") throw std::runtime_error("Unknown CPU implementation");
        omp_set_dynamic(0); Output c(w.n*w.n);
        auto start=Clock::now();
        if(mode=="baseline_avx2") baseline_multiply(w.a,w.b,c,w.n);
        else simd_multiply(w.a,w.b,c,w.n,threads);
        auto end=Clock::now();
        std::cout<<"CPU computation time (single run): "<<std::chrono::duration<double,std::milli>(end-start).count()<<" ms\n";
        save_verified(argv[3],w.n,c,reference_multiply(w.a,w.b,w.n));
        return 0;
    } catch(const std::exception& e) {std::cerr<<"ERROR: "<<e.what()<<'\n'; return 1;}
}
