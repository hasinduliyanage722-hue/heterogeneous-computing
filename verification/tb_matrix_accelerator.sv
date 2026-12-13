
`timescale 1ns/1ps

module tb_matrix_accelerator;

    localparam integer N = 4;

    logic clk = 0;
    logic reset;
    logic start;

    logic [N*N*8-1:0] matrix_a;
    logic [N*N*8-1:0] matrix_b;

    wire [N*N*32-1:0] matrix_c;

    wire busy;
    wire done;

    logic signed [7:0] A [0:N*N-1];
    logic signed [7:0] B [0:N*N-1];

    integer tests_passed = 0;

    matrix_accelerator #(.N(N)) dut (.*);

    always #5 clk = ~clk;

    task automatic run_test(input integer mode);

        integer expected;
        integer cycles;

        // Prepare input matrices
        for (integer i = 0; i < N*N; i++) begin

            case (mode)

                0: begin
                    A[i] = i + 1;
                    B[i] = i + 1;
                end

                1: begin
                    A[i] = 0;
                    B[i] = 0;
                end

                2: begin
                    A[i] = -128;
                    B[i] = 127;
                end

                3: begin
                    A[i] = -128;
                    B[i] = -128;
                end

                default: begin
                    A[i] = $urandom_range(255, 0);
                    B[i] = $urandom_range(255, 0);
                end

            endcase

        end

        @(negedge clk);

        for (integer i = 0; i < N*N; i++) begin

            matrix_a[i*8 +: 8] = A[i];
            matrix_b[i*8 +: 8] = B[i];

        end

        start = 1;

        @(posedge clk);
        #1;

        if (!busy || done)
            $fatal(1, "Start handshake failed");

        @(negedge clk);
        start = 0;

        // Check that inputs were captured internally
        matrix_a = '0;
        matrix_b = '0;

        // Wait for computation, with timeout
        cycles = 0;

        while (!done && cycles < 100) begin

            @(posedge clk);
            #1;

            cycles = cycles + 1;

        end

        if (!done)
            $fatal(1, "Accelerator timeout");

        if (busy)
            $fatal(1, "Busy did not clear");

        if (cycles != 3*N-2)
            $fatal(1, "Unexpected computation latency");

        // Independent reference calculation
        for (integer r = 0; r < N; r++) begin

            for (integer c = 0; c < N; c++) begin

                expected = 0;

                for (integer k = 0; k < N; k++) begin

                    expected = expected +
                        $signed(A[r*N+k]) *
                        $signed(B[k*N+c]);

                end

                if ($signed(
                    matrix_c[(r*N+c)*32 +: 32]
                ) !== expected) begin

                    $fatal(1,
                        "Mismatch at C[%0d][%0d]",
                        r, c);

                end
            end
        end

        tests_passed = tests_passed + 1;

        $display(
            "PASS: Test %0d | Cycles: %0d | Elements: %0d",
            tests_passed, cycles, N*N
        );

        @(posedge clk);
        #1;

        if (done)
            $fatal(1, "DONE pulse longer than one cycle");

    endtask

    initial begin

        reset = 1;
        start = 0;
        matrix_a = '0;
        matrix_b = '0;

        @(posedge clk);
        #1;

        @(negedge clk);
        reset = 0;

        // Directed tests
        run_test(0);
        run_test(1);
        run_test(2);
        run_test(3);

        // Randomized tests
        repeat (100)
            run_test(4);

        $display("------------------------------");

        $display("Total tests passed: %0d",
                 tests_passed);

        $display("Total elements verified: %0d",
                 tests_passed*N*N);

        $display("ALL MATRIX ACCELERATOR TESTS PASSED");

        $finish;

    end

endmodule
