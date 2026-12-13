
module processing_element (
    input  logic clk,
    input  logic reset,
    input  logic clear,

    input  logic signed [7:0] a_in,
    input  logic signed [7:0] b_in,

    input  logic a_valid_in,
    input  logic b_valid_in,

    output logic signed [7:0] a_out,
    output logic signed [7:0] b_out,

    output logic a_valid_out,
    output logic b_valid_out,

    output logic signed [31:0] accumulator
);

    (* use_dsp = "yes" *)
    logic signed [15:0] product;

    assign product = a_in * b_in;

    always_ff @(posedge clk) begin

        if (reset || clear) begin

            a_out       <= 0;
            b_out       <= 0;
            a_valid_out <= 0;
            b_valid_out <= 0;
            accumulator <= 0;

        end else begin

            // Forward inputs to neighbouring PEs
            a_out <= a_in;
            b_out <= b_in;

            a_valid_out <= a_valid_in;
            b_valid_out <= b_valid_in;

            // Accumulate only when both inputs are valid
            if (a_valid_in && b_valid_in)
                accumulator <= accumulator + 
               {{16{product[15]}}, product};

        end
    end

endmodule
