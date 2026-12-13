#include <iostream>
#include <cstdint>
#include <stdexcept>
#include <random>
#include <iomanip>
#include <vector>
#include <string>

#include "verilated.h"
#include "Vaxi_matrix_accelerator.h"

// Total simulated clock cycles
uint64_t cycle_count = 0;

// Store performance measurements
struct Timing
{
    uint64_t input_cycles = 0;
    uint64_t control_cycles = 0;
    uint64_t wait_cycles = 0;
    uint64_t output_cycles = 0;
    uint64_t total_cycles = 0;
};

// ----------------------------------------
// Generate one simulated clock cycle
// ----------------------------------------

void tick(Vaxi_matrix_accelerator& dut)
{
    dut.clk = 0;
    dut.eval();

    dut.clk = 1;
    dut.eval();

    dut.clk = 0;
    dut.eval();

    cycle_count++;
}

// ----------------------------------------
// Reset accelerator
// ----------------------------------------

void reset_accelerator(Vaxi_matrix_accelerator& dut)
{
    dut.clk = 0;
    dut.reset = 1;

    dut.s_axi_awaddr = 0;
    dut.s_axi_awprot = 0;
    dut.s_axi_awvalid = 0;

    dut.s_axi_wdata = 0;
    dut.s_axi_wstrb = 0;
    dut.s_axi_wvalid = 0;

    dut.s_axi_bready = 0;

    dut.s_axi_araddr = 0;
    dut.s_axi_arprot = 0;
    dut.s_axi_arvalid = 0;
    dut.s_axi_rready = 0;

    dut.s_axis_tdata = 0;
    dut.s_axis_tvalid = 0;
    dut.s_axis_tlast = 0;

    dut.m_axis_tready = 0;

    for (int i = 0; i < 4; i++)
        tick(dut);

    dut.reset = 0;

    tick(dut);
}

// ----------------------------------------
// Read AXI4-Lite STATUS
// ----------------------------------------

uint32_t read_status(Vaxi_matrix_accelerator& dut)
{
    dut.eval();

    if (dut.s_axi_rvalid)
        throw std::runtime_error(
            "Previous read response still pending");

    dut.s_axi_araddr = 0x04;
    dut.s_axi_arvalid = 1;
    dut.s_axi_rready = 0;

    dut.eval();

    int timeout = 0;

    while (!dut.s_axi_arready)
    {
        if (++timeout >= 100)
            throw std::runtime_error("AR timeout");

        tick(dut);
    }

    tick(dut);

    dut.s_axi_arvalid = 0;
    dut.eval();

    timeout = 0;

    while (!dut.s_axi_rvalid)
    {
        if (++timeout >= 100)
            throw std::runtime_error("R timeout");

        tick(dut);
    }

    uint32_t status = dut.s_axi_rdata;

    if (dut.s_axi_rresp != 0)
        throw std::runtime_error("AXI read failed");

    dut.s_axi_rready = 1;

    tick(dut);

    dut.s_axi_rready = 0;
    dut.eval();

    if (dut.s_axi_rvalid)
        throw std::runtime_error(
            "Read response did not clear");

    return status;
}

// ----------------------------------------
// Send one AXI4-Stream word
// ----------------------------------------

void send_word(
    Vaxi_matrix_accelerator& dut,
    uint32_t data,
    bool last)
{
    dut.s_axis_tdata = data;
    dut.s_axis_tvalid = 1;
    dut.s_axis_tlast = last;

    dut.eval();

    int timeout = 0;

    while (!dut.s_axis_tready)
    {
        if (++timeout >= 100)
            throw std::runtime_error(
                "Stream input timeout");

        tick(dut);
    }

    tick(dut);

    if (dut.input_error)
        throw std::runtime_error("Input packet error");

    dut.s_axis_tvalid = 0;
    dut.s_axis_tlast = 0;

    dut.eval();
}

// ----------------------------------------
// Send one 4x4 matrix
// ----------------------------------------

void send_matrix(
    Vaxi_matrix_accelerator& dut,
    const int8_t matrix[4][4],
    bool final_matrix)
{
    for (int row = 0; row < 4; row++)
    {
        uint32_t word = 0;

        for (int col = 0; col < 4; col++)
        {
            word |= uint32_t(static_cast<uint8_t>(matrix[row][col]))
                    << (col * 8);
        }

        bool last = final_matrix && (row == 3);

        send_word(dut, word, last);
    }
}

// ----------------------------------------
// Send START command
// ----------------------------------------

void start_accelerator(Vaxi_matrix_accelerator& dut)
{
    dut.s_axi_awaddr = 0x00;
    dut.s_axi_awvalid = 1;

    dut.s_axi_wdata = 1;
    dut.s_axi_wstrb = 0xF;
    dut.s_axi_wvalid = 1;

    dut.s_axi_bready = 0;

    bool address_sent = false;
    bool data_sent = false;

    for (int i = 0; i < 100; i++)
    {
        dut.eval();

        bool aw_handshake =
            dut.s_axi_awvalid && dut.s_axi_awready;

        bool w_handshake =
            dut.s_axi_wvalid && dut.s_axi_wready;

        tick(dut);

        if (aw_handshake)
        {
            address_sent = true;
            dut.s_axi_awvalid = 0;
        }

        if (w_handshake)
        {
            data_sent = true;
            dut.s_axi_wvalid = 0;
        }

        if (address_sent && data_sent)
            break;
    }

    if (!address_sent || !data_sent)
        throw std::runtime_error("AXI write timeout");

    dut.eval();

    int timeout = 0;

    while (!dut.s_axi_bvalid)
    {
        if (++timeout >= 100)
            throw std::runtime_error(
                "B response timeout");

        tick(dut);
    }

    uint32_t response = dut.s_axi_bresp;

    dut.s_axi_bready = 1;

    tick(dut);

    dut.s_axi_bready = 0;
    dut.eval();

    if (response != 0)
        throw std::runtime_error("START rejected");
}

// ----------------------------------------
// Wait for result
// ----------------------------------------

void wait_for_result(Vaxi_matrix_accelerator& dut)
{
    for (int i = 0; i < 100; i++)
    {
        uint32_t status = read_status(dut);

        bool busy = status & 0x1;
        bool done = status & 0x2;
        bool result_pending = status & 0x8;

        if (!busy && done && result_pending)
            return;
    }

    throw std::runtime_error("Calculation timeout");
}

// ----------------------------------------
// Receive result matrix
// ----------------------------------------

void receive_matrix(
    Vaxi_matrix_accelerator& dut,
    int32_t result[4][4])
{
    for (int i = 0; i < 16; i++)
    {
        dut.eval();

        int timeout = 0;

        while (!dut.m_axis_tvalid)
        {
            if (++timeout >= 100)
                throw std::runtime_error(
                    "Output timeout");

            tick(dut);
        }

        const uint32_t raw = dut.m_axis_tdata;
        // Decode the 32-bit two's-complement AXI payload portably.
        const int64_t signed_value = (raw & 0x80000000u)
            ? int64_t(raw) - (int64_t(1) << 32)
            : int64_t(raw);
        result[i / 4][i % 4] = static_cast<int32_t>(signed_value);

        bool expected_last = (i == 15);

        if (bool(dut.m_axis_tlast) != expected_last)
            throw std::runtime_error("Incorrect TLAST");

        dut.m_axis_tready = 1;

        tick(dut);

        dut.m_axis_tready = 0;
    }

    dut.eval();

    if (dut.m_axis_tvalid)
        throw std::runtime_error(
            "Unexpected extra output");
}

// ----------------------------------------
// Reusable FPGA multiplication function
// ----------------------------------------

Timing fpga_multiply(
    Vaxi_matrix_accelerator& dut,
    const int8_t A[4][4],
    const int8_t B[4][4],
    int32_t C[4][4])
{
    Timing timing;

    uint64_t total_start = cycle_count;
    uint64_t stage_start = cycle_count;

    // Stage 1: Input transfer
    send_matrix(dut, A, false);
    send_matrix(dut, B, true);

    timing.input_cycles = cycle_count - stage_start;

    // Stage 2: Control operations
    stage_start = cycle_count;

    uint32_t status = read_status(dut);

    // 0x4: inputs loaded
    // 0x6: inputs loaded + previous sticky DONE
    if (status != 0x4 && status != 0x6)
        throw std::runtime_error("Matrices not loaded");

    start_accelerator(dut);

    timing.control_cycles =
        cycle_count - stage_start;

    // Stage 3: Wait for completion
    stage_start = cycle_count;

    wait_for_result(dut);

    timing.wait_cycles =
        cycle_count - stage_start;

    // Stage 4: Receive results
    stage_start = cycle_count;

    receive_matrix(dut, C);

    timing.output_cycles =
        cycle_count - stage_start;

    // Verify final STATUS
    if (read_status(dut) != 0x2)
        throw std::runtime_error(
            "Incorrect final STATUS");

    timing.total_cycles =
        cycle_count - total_start;

    return timing;
}

// Host-side tiling: reuse the existing signed 4x4 accelerator.
// The CPU packs tiles and adds partial INT32 results; RTL is unchanged.
struct TiledResult {
    uint64_t transactions = 0;
    uint64_t cycles = 0;
};

TiledResult fpga_tiled_multiply(Vaxi_matrix_accelerator& dut,
    const std::vector<int8_t>& A, const std::vector<int8_t>& B,
    std::vector<int32_t>& C, int N)
{
    TiledResult stats;
    C.assign(N*N, 0);
    for (int i = 0; i < N; i += 4) {
        for (int j = 0; j < N; j += 4) {
            for (int k = 0; k < N; k += 4) {
                // Zero padding handles sizes not divisible by four.
                int8_t tileA[4][4] = {}, tileB[4][4] = {};
                int32_t partial[4][4] = {};
                for (int r = 0; r < 4; ++r) {
                    for (int c = 0; c < 4; ++c) {
                        if (i+r < N && k+c < N)
                            tileA[r][c] = A[(i+r)*N+k+c];
                        if (k+r < N && j+c < N)
                            tileB[r][c] = B[(k+r)*N+j+c];
                    }
                }
                Timing t = fpga_multiply(dut, tileA, tileB, partial);
                ++stats.transactions;
                stats.cycles += t.total_cycles;
                // Accumulate contributions from the shared dimension k.
                for (int r = 0; r < 4 && i+r < N; ++r)
                    for (int c = 0; c < 4 && j+c < N; ++c)
                        C[(i+r)*N+j+c] += partial[r][c];
            }
        }
    }
    return stats;
}

std::vector<int32_t> cpu_reference(const std::vector<int8_t>& A,
    const std::vector<int8_t>& B, int N)
{
    std::vector<int32_t> C(N*N, 0);
    for (int i = 0; i < N; ++i)
        for (int j = 0; j < N; ++j)
            for (int k = 0; k < N; ++k)
                C[i*N+j] += int32_t(A[i*N+k])*int32_t(B[k*N+j]);
    return C;
}

int main(int argc, char** argv)
{
    Verilated::commandArgs(argc, argv);
    Vaxi_matrix_accelerator dut;
    try {
        int N = 8;
        if (argc > 1) {
            std::size_t pos = 0;
            N = std::stoi(argv[1], &pos);
            if (pos != std::string(argv[1]).size())
                throw std::runtime_error("Invalid matrix size");
        }
        if (N < 1 || N > 128)
            throw std::runtime_error("Matrix size must be 1-128 for this simulation test");
        reset_accelerator(dut);
        if (read_status(dut) != 0)
            throw std::runtime_error("Reset failed");
        std::mt19937 rng(42);
        std::uniform_int_distribution<int> dist(-128, 127);
        std::vector<int8_t> A(N*N), B(N*N);
        for (int i = 0; i < N*N; ++i) {
            A[i] = static_cast<int8_t>(dist(rng));
            B[i] = static_cast<int8_t>(dist(rng));
        }
        const auto expected = cpu_reference(A, B, N);
        std::vector<int32_t> C;
        const uint64_t before = cycle_count;
        const auto stats = fpga_tiled_multiply(dut, A, B, C, N);
        if (stats.cycles != cycle_count-before)
            throw std::runtime_error("Cycle accounting mismatch");
        const uint64_t side = (N+3)/4;
        if (stats.transactions != side*side*side)
            throw std::runtime_error("Tile count mismatch");
        for (int i = 0; i < N*N; ++i) {
            if (C[i] != expected[i]) {
                std::cerr << "Mismatch at C[" << i/N << "][" << i%N
                          << "]: expected " << expected[i] << ", got " << C[i] << '\n';
                throw std::runtime_error("Matrix verification failed");
            }
        }
        std::cout << "Matrix size: " << N << " x " << N << '\n'
                  << "4x4 accelerator transactions: " << stats.transactions << '\n'
                  << "Total simulated AXI cycles: " << stats.cycles << '\n'
                  << std::fixed << std::setprecision(6)
                  << "Estimated AXI time at 100 MHz: " << stats.cycles/100000.0 << " ms\n"
                  << "FPGA first result: " << C[0] << '\n'
                  << "CPU first result: " << expected[0] << '\n'
                  << "Correctness: PASS\n"
                  << "Note: estimate excludes host packing, accumulation and physical link overhead.\n";
        dut.final();
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "ERROR: " << e.what() << '\n';
        dut.final();
        return 1;
    }
}
