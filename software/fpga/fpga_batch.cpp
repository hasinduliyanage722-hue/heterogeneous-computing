#define main original_fpga_benchmark_main
#include "axi_host_tiled.cpp"
#undef main
#include "../common/batch_io.hpp"
int main(int argc,char** argv) {
    Verilated::commandArgs(argc,argv);
    Vaxi_matrix_accelerator dut;
    try {
        auto cfg=batch_args(argc,argv,128);
        int rc=run_batch(cfg,[&](const std::vector<int8_t>& a,const std::vector<int8_t>& b,std::vector<int32_t>& c){
            auto start=std::chrono::steady_clock::now();
            // Reset for each independent job, while keeping one Verilator model alive.
            reset_accelerator(dut);
            if(read_status(dut)!=0) throw std::runtime_error("Reset failed");
            auto stats=fpga_tiled_multiply(dut,a,b,c,cfg.n);
            uint64_t tiles=(cfg.n+3)/4;
            if(stats.cycles!=45*tiles*tiles*tiles) throw std::runtime_error("Unexpected AXI cycles");
            return BatchMetrics{std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count(),stats.cycles};
        });
        dut.final(); return rc;
    } catch(const std::exception& e) { std::cerr<<"ERROR: "<<e.what()<<'\n'; dut.final(); return 1; }
}
