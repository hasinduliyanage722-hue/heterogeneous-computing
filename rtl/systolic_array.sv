
module systolic_array #(
    parameter integer N = 4
)(
    input logic clk,
    input logic reset,
    input logic clear,

    input logic [N*8-1:0] a_in,
    input logic [N*8-1:0] b_in,

    input logic [N-1:0] a_valid,
    input logic [N-1:0] b_valid,

    output wire [N*N*32-1:0] c_out
);

    wire signed [7:0] a_link [0:N-1][0:N];
    wire signed [7:0] b_link [0:N][0:N-1];

    wire av_link [0:N-1][0:N];
    wire bv_link [0:N][0:N-1];

    genvar r, c;

    generate

        for (r = 0; r < N; r = r + 1) begin : input_rows

            assign a_link[r][0] = a_in[r*8 +: 8];
            assign av_link[r][0] = a_valid[r];

        end

        for (c = 0; c < N; c = c + 1) begin : input_cols

            assign b_link[0][c] = b_in[c*8 +: 8];
            assign bv_link[0][c] = b_valid[c];

        end

        for (r = 0; r < N; r = r + 1) begin : rows
            for (c = 0; c < N; c = c + 1) begin : cols

                processing_element pe (
                    .clk(clk),
                    .reset(reset),
                    .clear(clear),

                    .a_in(a_link[r][c]),
                    .b_in(b_link[r][c]),

                    .a_valid_in(av_link[r][c]),
                    .b_valid_in(bv_link[r][c]),

                    .a_out(a_link[r][c+1]),
                    .b_out(b_link[r+1][c]),

                    .a_valid_out(av_link[r][c+1]),
                    .b_valid_out(bv_link[r+1][c]),

                    .accumulator(
                        c_out[(r*N+c)*32 +: 32]
                    )
                );

            end
        end

    endgenerate

endmodule
