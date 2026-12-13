#define main original_cpu_benchmark_main
#include "cpu_benchmark.cpp"
#undef main
#include "../common/batch_io.hpp"
int main(int argc,char** argv) {
    try {
        if(argc!=6) throw std::runtime_error("Usage: cpu_batch implementation N jobs input.bin output.bin");
        std::string mode=argv[1]; auto cfg=batch_args(argc-1,argv+1,2048);
        int threads=1;
        if(mode=="parallel_simd_6") threads=6;
        else if(mode=="parallel_simd_12") threads=12;
        else if(mode!="explicit_simd" && mode!="baseline_avx2" && mode!="reference") throw std::runtime_error("Unknown CPU mode");
        omp_set_dynamic(0);
        return run_batch(cfg,[&](const Input& a,const Input& b,Output& c){
            auto start=Clock::now();
            if(mode=="reference") c=reference_multiply(a,b,cfg.n);
            else if(mode=="baseline_avx2") baseline_multiply(a,b,c,cfg.n);
            else simd_multiply(a,b,c,cfg.n,threads);
            return BatchMetrics{std::chrono::duration<double,std::milli>(Clock::now()-start).count(),0};
        });
    } catch(const std::exception& e) { std::cerr<<"ERROR: "<<e.what()<<'\n'; return 1; }
}
