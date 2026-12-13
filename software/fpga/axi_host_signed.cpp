#include <iostream>
#include <cstdint>
#include <stdexcept>
#include <random>
#include <iomanip>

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

// ----------------------------------------
// CPU reference matrix multiplication
// ----------------------------------------

void cpu_multiply(
    const int8_t A[4][4],
    const int8_t B[4][4],
    int32_t C[4][4])
{
    for (int row = 0; row < 4; row++)
    {
        for (int col = 0; col < 4; col++)
        {
            C[row][col] = 0;

            for (int k = 0; k < 4; k++)
            {
                C[row][col] +=
                    int32_t(A[row][k]) *
                    int32_t(B[k][col]);
            }
        }
    }
}

// ----------------------------------------
// Compare CPU and FPGA outputs
// ----------------------------------------

void verify_results(
    const int32_t expected[4][4],
    const int32_t actual[4][4])
{
    for (int row = 0; row < 4; row++)
    {
        for (int col = 0; col < 4; col++)
        {
            if (expected[row][col] != actual[row][col])
            {
                std::cerr
                    << "Mismatch at C["
                    << row << "][" << col << "]"
                    << ": expected "
                    << expected[row][col]
                    << ", received "
                    << actual[row][col]
                    << "\n";

                throw std::runtime_error(
                    "Matrix verification failed");
            }
        }
    }
}

// ----------------------------------------
// Run one complete verification test
// ----------------------------------------

Timing run_test(
    Vaxi_matrix_accelerator& dut,
    const int8_t A[4][4],
    const int8_t B[4][4])
{
    int32_t cpu_result[4][4] = {};
    int32_t fpga_result[4][4] = {};

    cpu_multiply(A, B, cpu_result);

    Timing timing =
        fpga_multiply(dut, A, B, fpga_result);

    verify_results(cpu_result, fpga_result);

    return timing;
}

// ----------------------------------------
// Main application
// ----------------------------------------

int main(int argc, char** argv)
{
    Verilated::commandArgs(argc, argv);

    Vaxi_matrix_accelerator dut;

    try
    {
        std::cout
            << "Starting FPGA host application\n";

        reset_accelerator(dut);

        if (read_status(dut) != 0)
            throw std::runtime_error("Reset failed");

        std::cout << "PASS: Accelerator reset\n";

        // Predefined matrices
        const int8_t A[4][4] = {
            {1,  2,  3,  4},
            {5,  6,  7,  8},
            {9, 10, 11, 12},
            {13,14, 15, 16}
        };

        const int8_t B[4][4] = {
            {16,15,14,13},
            {12,11,10, 9},
            {8,  7, 6, 5},
            {4,  3, 2, 1}
        };

        const int8_t identity[4][4] = {
            {1,0,0,0},
            {0,1,0,0},
            {0,0,1,0},
            {0,0,0,1}
        };

        const int8_t zero[4][4] = {};

        // Three predefined tests
        Timing first_timing = run_test(dut, A, B);

        std::cout << "PASS: Standard matrix test\n";

        run_test(dut, identity, B);

        std::cout << "PASS: Identity matrix test\n";

        run_test(dut, zero, B);

        std::cout << "PASS: Zero matrix test\n";

        // Directed signed extreme tests: each element is -65024 or 65536.
        int8_t min_matrix[4][4];
        int8_t max_matrix[4][4];
        for (int row = 0; row < 4; ++row)
            for (int col = 0; col < 4; ++col) {
                min_matrix[row][col] = -128;
                max_matrix[row][col] = 127;
            }
        run_test(dut, min_matrix, max_matrix);
        std::cout << "PASS: Negative extreme test (-65024 per element)\n";
        run_test(dut, min_matrix, min_matrix);
        std::cout << "PASS: Positive extreme test (65536 per element)\n";

        // Random number generator
        // Fixed seed for repeatable testing
        std::mt19937 rng(42);

        std::uniform_int_distribution<int>
            distribution(-128, 127);

        const int random_tests = 100;

        Timing totals;

        std::cout
            << "\nStarting randomised tests...\n";

        for (int test = 0; test < random_tests; test++)
        {
            int8_t random_A[4][4];
            int8_t random_B[4][4];

            // Generate two random matrices
            for (int row = 0; row < 4; row++)
            {
                for (int col = 0; col < 4; col++)
                {
                    random_A[row][col] =
                        int8_t(distribution(rng));

                    random_B[row][col] =
                        int8_t(distribution(rng));
                }
            }

            Timing timing = run_test(
                dut, random_A, random_B);

            totals.input_cycles +=
                timing.input_cycles;

            totals.control_cycles +=
                timing.control_cycles;

            totals.wait_cycles +=
                timing.wait_cycles;

            totals.output_cycles +=
                timing.output_cycles;

            totals.total_cycles +=
                timing.total_cycles;

            if ((test + 1) % 10 == 0)
            {
                std::cout
                    << "PASS: "
                    << test + 1
                    << "/"
                    << random_tests
                    << " random tests\n";
            }
        }

        // Performance measurements
        std::cout
            << "\n--- FIRST TEST TIMING ---\n";

        std::cout
            << "Input transfer: "
            << first_timing.input_cycles
            << " cycles\n";

        std::cout
            << "Control operations: "
            << first_timing.control_cycles
            << " cycles\n";

        std::cout
            << "Wait for result: "
            << first_timing.wait_cycles
            << " cycles\n";

        std::cout
            << "Output transfer: "
            << first_timing.output_cycles
            << " cycles\n";

        std::cout
            << "Total: "
            << first_timing.total_cycles
            << " cycles\n";

        // Average performance
        std::cout
            << "\n--- AVERAGE RANDOM TEST TIMING ---\n";

        std::cout << std::fixed
                  << std::setprecision(2);

        std::cout
            << "Input transfer: "
            << double(totals.input_cycles)
               / random_tests
            << " cycles\n";

        std::cout
            << "Control operations: "
            << double(totals.control_cycles)
               / random_tests
            << " cycles\n";

        std::cout
            << "Wait for result: "
            << double(totals.wait_cycles)
               / random_tests
            << " cycles\n";

        std::cout
            << "Output transfer: "
            << double(totals.output_cycles)
               / random_tests
            << " cycles\n";

        std::cout
            << "Average total: "
            << double(totals.total_cycles)
               / random_tests
            << " cycles\n";

        std::cout
            << "\n--------------------------------\n";

        std::cout
            << "ALL 105 MATRIX TESTS PASSED\n";

        std::cout
            << "1680 matrix elements verified\n";

        std::cout
            << "--------------------------------\n";
    }
    catch (const std::exception& e)
    {
        std::cerr << "ERROR: " << e.what() << "\n";

        dut.final();

        return 1;
    }

    dut.final();

    return 0;
}
