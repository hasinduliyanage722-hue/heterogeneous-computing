
module matrix_accelerator #(
    parameter integer N = 4
)(
    input logic clk,
    input logic reset,
    input logic start,

    input logic [N*N*8-1:0] matrix_a,
    input logic [N*N*8-1:0] matrix_b,

    output logic busy,
    output logic done,

    output wire [N*N*32-1:0] matrix_c
);

    localparam integer LAST_STEP = 3*N - 3;

    localparam integer STEP_WIDTH =
        (LAST_STEP < 1) ? 1 : $clog2(LAST_STEP+1);

    logic [STEP_WIDTH-1:0] step;

    logic [N*N*8-1:0] a_buffer;
    logic [N*N*8-1:0] b_buffer;

    logic [N*8-1:0] a_stream;
    logic [N*8-1:0] b_stream;

    logic [N-1:0] a_valid;
    logic [N-1:0] b_valid;

    wire accept_start;

    assign accept_start = start && !busy;

    // Systolic array instance
    systolic_array #(.N(N)) array_inst (
        .clk(clk),
        .reset(reset),
        .clear(accept_start),

        .a_in(a_stream),
        .b_in(b_stream),

        .a_valid(a_valid),
        .b_valid(b_valid),

        .c_out(matrix_c)
    );

    // Combinational input scheduler
    always_comb begin

        a_stream = '0;
        b_stream = '0;

        a_valid = '0;
        b_valid = '0;

        if (busy) begin

            for (integer i = 0; i < N; i = i + 1) begin

                if (int'(step) >= i &&
                    int'(step) < i + N) begin

                    a_stream[i*8 +: 8] =
                        a_buffer[
                            (i*N + int'(step)-i)*8 +: 8
                        ];

                    b_stream[i*8 +: 8] =
                        b_buffer[
                            ((int'(step)-i)*N+i)*8 +: 8
                        ];

                    a_valid[i] = 1'b1;
                    b_valid[i] = 1'b1;

                end
            end
        end
    end

    // Sequential controller
    always_ff @(posedge clk) begin

        if (reset) begin

            busy <= 0;
            done <= 0;
            step <= 0;

            a_buffer <= '0;
            b_buffer <= '0;

        end else begin

            done <= 0;

            if (accept_start) begin

                a_buffer <= matrix_a;
                b_buffer <= matrix_b;

                step <= 0;
                busy <= 1;

            end else if (busy) begin

                if (step == STEP_WIDTH'(LAST_STEP)) begin

                    busy <= 0;
                    done <= 1;

                end else begin

                    step <= step + 1'b1;

                end
            end
        end
    end

endmodule
