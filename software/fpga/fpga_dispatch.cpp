#define main original_fpga_benchmark_main
#include "axi_host_tiled.cpp"
#undef main
#include "../common/matrix_io.hpp"
#include <chrono>
int main(int argc,char** argv) {
    Verilated::commandArgs(argc,argv);
    Vaxi_matrix_accelerator dut;
    try {
        if(argc!=3) throw std::runtime_error("Usage: fpga_dispatch input output");
        auto w=read_workload(argv[1],128);
        reset_accelerator(dut);
        if(read_status(dut)!=0) throw std::runtime_error("Reset failed");
        std::vector<int32_t> c;
        auto begin=std::chrono::steady_clock::now();
        auto stats=fpga_tiled_multiply(dut,w.a,w.b,c,w.n);
        auto end=std::chrono::steady_clock::now();
        std::cout<<"Execution: Verilator RTL simulation (not physical FPGA)\n"
                 <<"Simulated AXI cycles: "<<stats.cycles<<"\n"
                 <<"Estimated AXI time at 100 MHz: "<<stats.cycles/100000.0<<" ms\n"
                 <<"Actual simulation wall time (includes host tiling): "<<std::chrono::duration<double,std::milli>(end-begin).count()<<" ms\n";
        save_verified(argv[2],w.n,c,cpu_reference(w.a,w.b,w.n)); dut.final(); return 0;
    } catch(const std::exception& e) {std::cerr<<"ERROR: "<<e.what()<<'\n'; dut.final(); return 1;}
}
