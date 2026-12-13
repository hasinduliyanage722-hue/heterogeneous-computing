#include <algorithm>
#include <chrono>
#include <cstdint>
#include <iomanip>
#include <immintrin.h>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>
#include <omp.h>

using Input = std::vector<int8_t>;
using Output = std::vector<int32_t>;
using Clock = std::chrono::steady_clock;

// Independent reference: one dot product per output element.
Output reference_multiply(const Input& A, const Input& B, int N) {
    Output C(N*N, 0);
    for (int i=0; i<N; ++i)
        for (int j=0; j<N; ++j) {
            int32_t sum=0;
            for (int k=0; k<N; ++k)
                sum += int32_t(A[i*N+k])*int32_t(B[k*N+j]);
            C[i*N+j]=sum;
        }
    return C;
}

// Existing CPU baseline, with compiler optimizations enabled.
void baseline_multiply(const Input& A, const Input& B, Output& C, int N) {
    std::fill(C.begin(), C.end(), 0);
    for (int i=0; i<N; ++i)
        for (int k=0; k<N; ++k)
            for (int j=0; j<N; ++j)
                C[i*N+j] += A[i*N+k]*B[k*N+j];
}

// One block of output rows: no overlap with another worker's rows.
void simd_row_block(const Input& A, const Input& B, Output& C, int N, int ii) {
    constexpr int BLOCK=32;
    for (int kk=0; kk<N; kk+=BLOCK)
        for (int jj=0; jj<N; jj+=BLOCK)
            for (int i=ii; i<std::min(ii+BLOCK,N); ++i)
                for (int k=kk; k<std::min(kk+BLOCK,N); ++k) {
                    int j=jj, limit=std::min(jj+BLOCK,N);
                    __m256i a=_mm256_set1_epi32(A[i*N+k]);
                    for (; j+8<=limit; j+=8) {
                        __m128i b8=_mm_loadl_epi64(reinterpret_cast<const __m128i*>(&B[k*N+j]));
                        __m256i b=_mm256_cvtepi8_epi32(b8);
                        __m256i c=_mm256_loadu_si256(reinterpret_cast<const __m256i*>(&C[i*N+j]));
                        c=_mm256_add_epi32(c,_mm256_mullo_epi32(a,b));
                        _mm256_storeu_si256(reinterpret_cast<__m256i*>(&C[i*N+j]),c);
                    }
                    for (; j<limit; ++j) C[i*N+j]+=A[i*N+k]*B[k*N+j];
                }
}

void simd_multiply(const Input& A, const Input& B, Output& C, int N, int threads) {
    std::fill(C.begin(), C.end(), 0);
    if (threads==1) {
        for (int ii=0; ii<N; ii+=32) simd_row_block(A,B,C,N,ii);
    } else {
        #pragma omp parallel for schedule(static) num_threads(threads)
        for (int ii=0; ii<N; ii+=32) simd_row_block(A,B,C,N,ii);
    }
}

double median(std::vector<double> values) {
    std::sort(values.begin(),values.end());
    size_t n=values.size();
    return n%2 ? values[n/2] : (values[n/2-1]+values[n/2])/2.0;
}

int main(int argc, char** argv) {
    try {
        int N=512;
        if (argc>2) throw std::runtime_error("Too many arguments");
        if (argc==2) {
            size_t pos=0;
            N=std::stoi(argv[1],&pos);
            if (pos!=std::string(argv[1]).size()) throw std::runtime_error("Invalid matrix size");
        }
        if (N<1 || N>2048) throw std::runtime_error("Matrix size must be 1-2048");
        constexpr int RUNS=20;
        omp_set_dynamic(0);
        Input A(N*N),B(N*N);
        Output C(N*N);
        std::mt19937 rng(42);
        std::uniform_int_distribution<int> dist(-128,127);
        for (int i=0;i<N*N;++i) {
            A[i]=static_cast<int8_t>(dist(rng));
            B[i]=static_cast<int8_t>(dist(rng));
        }
        const Output expected=reference_multiply(A,B,N);
        struct Mode { const char* name; int threads; bool baseline; };
        const Mode modes[]={{"baseline_avx2",1,true},{"explicit_simd",1,false},
                            {"parallel_simd_6",6,false},{"parallel_simd_12",12,false}};
        bool all_correct=true;
        for (const auto& mode:modes) {
            auto multiply=[&]() {
                if (mode.baseline) baseline_multiply(A,B,C,N);
                else simd_multiply(A,B,C,N,mode.threads);
            };
            multiply(); // Warm up, including the OpenMP team where applicable.
            bool correct=(C==expected);
            std::vector<double> times;
            times.reserve(RUNS);
            for (int r=0;r<RUNS;++r) {
                auto start=Clock::now();
                multiply(); // Include required output clearing and parallel overhead.
                auto end=Clock::now();
                times.push_back(std::chrono::duration<double,std::milli>(end-start).count());
                if (C!=expected) correct=false; // Verify every run outside timed region.
            }
            all_correct &= correct;
            std::cout << mode.name << ',' << N << ',' << mode.threads << ',' << RUNS << ','
                      << std::fixed << std::setprecision(9) << median(times) << ','
                      << C[0] << ',' << expected[0] << ',' << (correct?"PASS":"FAIL") << '\n';
        }
        return all_correct?0:1;
    } catch (const std::exception& e) {
        std::cerr << "ERROR: " << e.what() << '\n';
        return 1;
    }
}
