#pragma once
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>
#include <string>
struct Workload { int n; std::vector<int8_t> a,b; };
inline Workload read_workload(const char* path, int maximum) {
    std::ifstream f(path); int n=0;
    if (!(f>>n) || n<1 || n>maximum) throw std::runtime_error("Invalid input matrix size");
    Workload w{n,std::vector<int8_t>(n*n),std::vector<int8_t>(n*n)};
    for (auto* v : {&w.a,&w.b}) for(auto& x : *v) {
        int y; if (!(f>>y) || y<-128 || y>127) throw std::runtime_error("Expected signed INT8 values");
        x=static_cast<int8_t>(y);
    }
    std::string extra; if(f>>extra) throw std::runtime_error("Extra input data");
    return w;
}
inline void save_verified(const char* path, int n, const std::vector<int32_t>& c, const std::vector<int32_t>& expected) {
    if(c!=expected || c.size()!=size_t(n)*n) throw std::runtime_error("Full matrix verification failed");
    std::ofstream f(path); f<<n<<'\n';
    for(int i=0;i<n;++i) { for(int j=0;j<n;++j) f<<c[i*n+j]<<(j+1==n?'\n':' '); }
    f.close(); if(!f) throw std::runtime_error("Output write failed");
    std::cout<<"First result: "<<c[0]<<"\nVerified elements: "<<c.size()<<"\nCorrectness: PASS\n";
}
