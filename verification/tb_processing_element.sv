
`timescale 1ns/1ps

module tb_processing_element;

    logic clk = 0;
    logic reset, clear;

    logic signed [7:0] a_in, b_in;
    logic a_valid_in, b_valid_in;

    logic signed [7:0] a_out, b_out;
    logic a_valid_out, b_valid_out;

    logic signed [31:0] accumulator;

    processing_element dut (.*);

    // 100 MHz simulation clock
    always #5 clk = ~clk;

    task automatic check_mac(
        input logic signed [7:0] a,
        input logic signed [7:0] b,
        input logic va,
        input logic vb,
        input logic signed [31:0] expected
    );

        @(negedge clk);

        a_in = a;
        b_in = b;
        a_valid_in = va;
        b_valid_in = vb;

        @(posedge clk);
        #1;

        if (accumulator !== expected)
            $fatal(1, "Accumulator mismatch: expected %0d, got %0d",
                   expected, accumulator);

        if (a_out !== a || b_out !== b)
            $fatal(1, "Forwarding error");

        if (a_valid_out !== va || b_valid_out !== vb)
            $fatal(1, "Valid forwarding error");

        $display("PASS: A=%0d B=%0d Valid=%b%b Accumulator=%0d",
                 a, b, va, vb, accumulator);

    endtask

    initial begin

        reset = 1;
        clear = 0;
        a_in = 0;
        b_in = 0;
        a_valid_in = 0;
        b_valid_in = 0;

        @(posedge clk);
        #1;

        if (accumulator !== 0)
            $fatal(1, "Reset failed");

        @(negedge clk);
        reset = 0;

        // Normal multiplication and accumulation
        check_mac(2, 6, 1, 1, 12);
        check_mac(3, 8, 1, 1, 36);

        // Invalid input: accumulator must hold
        check_mac(10, 10, 0, 1, 36);
        check_mac(10, 10, 1, 0, 36);

        // Signed arithmetic
        check_mac(-128, 127, 1, 1, -16220);
        check_mac(-128, -128, 1, 1, 164);

        // Clear before a new computation
        @(negedge clk);
        clear = 1;

        @(posedge clk);
        #1;

        if (accumulator !== 0 ||
            a_valid_out !== 0 ||
            b_valid_out !== 0)
            $fatal(1, "Clear failed");

        $display("PASS: Clear operation");

        @(negedge clk);
        clear = 0;
        a_valid_in = 0;
        b_valid_in = 0;

        check_mac(5, 5, 1, 1, 25);

        $display("ALL PE TESTS PASSED");

        $finish;

    end

endmodule
