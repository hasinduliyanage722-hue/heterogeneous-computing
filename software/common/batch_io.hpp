#pragma once
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

// Binary format: no header; each job has N*N signed INT8 A values,
// then N*N signed INT8 B values. Output is N*N little-endian INT32 per job.
// This build targets x86-64 WSL, which is little-endian.
struct BatchArgs { int n, jobs; const char* input; const char* output; };
inline int batch_int(const char* s, int limit) {
    size_t used=0; int v=std::stoi(s,&used);
    if (s[used]!='\0' || v<1 || v>limit) throw std::runtime_error("Invalid size/job count");
    return v;
}
inline BatchArgs batch_args(int argc,char** argv,int max_n) {
    if(argc!=5) throw std::runtime_error("Usage: backend N jobs input.bin output.bin");
    return {batch_int(argv[1],max_n),batch_int(argv[2],1000),argv[3],argv[4]};
}
struct BatchMetrics { double processing_ms; uint64_t cycles=0; };
template<class Compute> int run_batch(BatchArgs cfg, Compute compute) {
    if(std::string(cfg.input)==cfg.output) throw std::runtime_error("Input and output must differ");
    const uint32_t endian=1;
    if(*reinterpret_cast<const unsigned char*>(&endian)!=1) throw std::runtime_error("Little-endian host required");
    const size_t cells=size_t(cfg.n)*cfg.n;
    std::ifstream in(cfg.input,std::ios::binary|std::ios::ate);
    if(!in || in.tellg()!=std::streamoff(2*cells*cfg.jobs)) throw std::runtime_error("Incorrect binary input length");
    in.seekg(0);
    std::ofstream out(cfg.output,std::ios::binary|std::ios::trunc);
    if(!out) throw std::runtime_error("Cannot open output");
    std::vector<int8_t> a(cells),b(cells); std::vector<int32_t> c(cells);
    std::cout<<std::setprecision(12);
    for(int j=0;j<cfg.jobs;++j) {
        in.read(reinterpret_cast<char*>(a.data()),cells);
        in.read(reinterpret_cast<char*>(b.data()),cells);
        if(!in) throw std::runtime_error("Input read failed");
        auto metrics=compute(a,b,c);
        if(c.size()!=cells) throw std::runtime_error("Incorrect output size");
        out.write(reinterpret_cast<const char*>(c.data()),cells*sizeof(int32_t));
        if(!out) throw std::runtime_error("Output write failed");
        std::cout<<"JOB "<<j+1<<" processing_ms "<<metrics.processing_ms<<" axi_cycles "<<metrics.cycles<<'\n';
    }
    out.close(); if(!out) throw std::runtime_error("Output close failed");
    std::cout<<"BATCH_COMPLETE "<<cfg.jobs<<'\n';
    return 0;
}
