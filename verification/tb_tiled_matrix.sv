
`timescale 1ns/1ps

module tb_tiled_matrix;

    localparam integer TILE = 4;
    localparam integer MAX_N = 16;

    logic clk = 0;
    logic reset;
    logic start;

    logic [127:0] matrix_a;
    logic [127:0] matrix_b;

    wire [511:0] matrix_c;
    wire busy;
    wire done;

    logic signed [7:0] A [0:MAX_N*MAX_N-1];
    logic signed [7:0] B [0:MAX_N*MAX_N-1];

    logic signed [31:0] C [0:MAX_N*MAX_N-1];

    integer tile_count = 0;
    integer tests_passed = 0;
    integer elements_verified = 0;

    matrix_accelerator #(.N(TILE)) dut (.*);

    always #5 clk = ~clk;

    // Execute one 4x4 multiplication
    task automatic run_tile(
        input logic [127:0] tile_a,
        input logic [127:0] tile_b
    );

        @(negedge clk);

        matrix_a = tile_a;
        matrix_b = tile_b;
        start = 1;

        @(posedge clk);
        #1;

        if (busy !== 1'b1 || done !== 1'b0)
            $fatal(1, "Start handshake failed");

        @(negedge clk);
        start = 0;

        // Wait for the 10 computation cycles
        for (integer cycle = 0; cycle < 10; cycle++) begin

            @(posedge clk);
            #1;

            if (cycle < 9 &&
                (done !== 1'b0 || busy !== 1'b1))
                $fatal(1, "Premature completion");

        end

        if (done !== 1'b1 || busy !== 1'b0)
            $fatal(1, "Tile completion failed");

        tile_count = tile_count + 1;

    endtask

    // Multiply two NxN matrices using tiles
    task automatic run_test(
        input integer n,
        input integer mode
    );

        logic [127:0] tile_a;
        logic [127:0] tile_b;

        longint signed expected;

        tile_count = 0;

        // Generate input matrices
        for (integer i = 0; i < n*n; i++) begin

            case (mode)

                0: begin
                    A[i] = 2;
                    B[i] = 3;
                end

                1: begin
                    A[i] = -128;
                    B[i] = 127;
                end

                2: begin
                    A[i] = 0;
                    B[i] = 0;
                end

                default: begin
                    A[i] = $urandom_range(255, 0);
                    B[i] = $urandom_range(255, 0);
                end

            endcase

            C[i] = 0;

        end

        // Iterate through output tile rows
        for (integer tr = 0; tr < n; tr += TILE) begin

            // Iterate through output tile columns
            for (integer tc = 0; tc < n; tc += TILE) begin

                // Iterate through shared dimension
                for (integer tk = 0; tk < n; tk += TILE) begin

                    tile_a = '0;
                    tile_b = '0;

                    // Extract A and B tiles
                    for (integer r = 0; r < TILE; r++) begin
                        for (integer c = 0; c < TILE; c++) begin

                            if (tr+r < n && tk+c < n)
                                tile_a[(r*TILE+c)*8 +: 8] =
                                    A[(tr+r)*n+tk+c];

                            if (tk+r < n && tc+c < n)
                                tile_b[(r*TILE+c)*8 +: 8] =
                                    B[(tk+r)*n+tc+c];

                        end
                    end

                    // Execute on existing accelerator
                    run_tile(tile_a, tile_b);

                    // Accumulate partial results
                    for (integer r = 0; r < TILE; r++) begin
                        for (integer c = 0; c < TILE; c++) begin

                            if (tr+r < n && tc+c < n)
                                C[(tr+r)*n+tc+c] =
                                    C[(tr+r)*n+tc+c] +
                                    $signed(
                                        matrix_c[
                                            (r*TILE+c)*32 +: 32
                                        ]
                                    );

                        end
                    end

                end
            end
        end

        // Independent reference calculation
        for (integer r = 0; r < n; r++) begin
            for (integer c = 0; c < n; c++) begin

                expected = 0;

                for (integer k = 0; k < n; k++) begin

                    expected = expected +
                        $signed(A[r*n+k]) *
                        $signed(B[k*n+c]);

                end

                if ($signed(C[r*n+c]) !== expected)
                    $fatal(1,
                        "Mismatch N=%0d C[%0d][%0d]",
                        n, r, c);

            end
        end

        tests_passed++;
        elements_verified += n*n;

        $display(
            "PASS: %0dx%0d | Tile requests: %0d | Elements: %0d",
            n, n, tile_count, n*n
        );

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

        run_test(1, 0);
        run_test(4, 1);
        run_test(5, 3);
        run_test(8, 0);
        run_test(9, 3);
        run_test(16, 3);

        $display("------------------------------");

        $display("Tests passed: %0d",
                 tests_passed);

        $display("Elements verified: %0d",
                 elements_verified);

        $display("ALL TILED MATRIX TESTS PASSED");

        $finish;

    end

endmodule
