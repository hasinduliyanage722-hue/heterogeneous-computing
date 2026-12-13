
`timescale 1ns/1ps

module tb_systolic_array_2x2;

    logic clk = 0;
    logic reset;
    logic clear;

    logic [15:0] a_in;
    logic [15:0] b_in;

    logic [1:0] a_valid;
    logic [1:0] b_valid;

    wire [127:0] c_out;

    systolic_array_2x2 dut (.*);

    always #5 clk = ~clk;

    task automatic step(
        input logic signed [7:0] a0, a1,
        input logic signed [7:0] b0, b1,
        input logic [1:0] av, bv
    );

        @(negedge clk);

        a_in = {a1, a0};
        b_in = {b1, b0};

        a_valid = av;
        b_valid = bv;

        @(posedge clk);
        #1;

        $display("C = [%0d %0d; %0d %0d]",
            $signed(c_out[31:0]),
            $signed(c_out[63:32]),
            $signed(c_out[95:64]),
            $signed(c_out[127:96])
        );

    endtask

    task automatic check_result(
        input logic signed [31:0] c00, c01, c10, c11
    );

        if (c_out !== {c11, c10, c01, c00})
            $fatal(1, "Matrix result mismatch");

    endtask

    initial begin

        reset = 1;
        clear = 0;

        a_in = 0;
        b_in = 0;
        a_valid = 0;
        b_valid = 0;

        @(posedge clk);
        #1;

        check_result(0, 0, 0, 0);

        @(negedge clk);
        reset = 0;

        // TEST 1: Positive matrix values
        $display("TEST 1");

        step(2, 0, 6, 0, 2'b01, 2'b01);
        check_result(12, 0, 0, 0);

        step(3, 4, 8, 7, 2'b11, 2'b11);
        check_result(36, 14, 24, 0);

        step(0, 5, 0, 9, 2'b10, 2'b10);
        check_result(36, 41, 64, 28);

        step(0, 0, 0, 0, 2'b00, 2'b00);
        check_result(36, 41, 64, 73);

        $display("PASS: Positive matrix multiplication");

        // Clear the array
        @(negedge clk);
        clear = 1;

        @(posedge clk);
        #1;

        check_result(0, 0, 0, 0);

        @(negedge clk);
        clear = 0;

        // TEST 2: Signed matrix values
        $display("TEST 2");

        step(-1, 0, 5, 0, 2'b01, 2'b01);
        step(2, 3, -7, -6, 2'b11, 2'b11);
        step(0, -4, 0, 8, 2'b10, 2'b10);
        step(0, 0, 0, 0, 2'b00, 2'b00);

        check_result(-19, 22, 43, -50);

        $display("PASS: Signed matrix multiplication");
        $display("ALL 2x2 SYSTOLIC ARRAY TESTS PASSED");

        $finish;

    end

endmodule
