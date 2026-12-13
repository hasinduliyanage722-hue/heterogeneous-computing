
module axi_stream_adapter (
    input logic clk,
    input logic reset,

    // AXI-Stream input interface
    input  logic [31:0] s_axis_tdata,
    input  logic        s_axis_tvalid,
    output wire         s_axis_tready,
    input  logic        s_axis_tlast,

    // AXI-Stream output interface
    output wire [31:0] m_axis_tdata,
    output wire        m_axis_tvalid,
    input  logic       m_axis_tready,
    output wire        m_axis_tlast,

    // Input matrices for accelerator
    output logic [127:0] matrix_a,
    output logic [127:0] matrix_b,

    output logic inputs_loaded,
    input  logic consume_inputs,

    // Result from accelerator
    input logic [511:0] matrix_c,
    input logic result_valid,

    output logic result_pending,

    // Malformed input packet indication
    output logic input_error
);

    // Input transfer counter: 0 to 7
    logic [2:0] input_word;

    // Output transfer counter: 0 to 15
    logic [3:0] output_word;

    // Storage for completed result
    logic [511:0] result_buffer;

    // Discard malformed packet until TLAST
    logic draining;

    // Input handshake
    assign s_axis_tready =
        !reset && !inputs_loaded;

    // Output interface
    assign m_axis_tvalid =
        !reset && result_pending;

    assign m_axis_tdata =
        result_buffer[
            int'(output_word)*32 +: 32
        ];

    assign m_axis_tlast =
        m_axis_tvalid && (output_word == 4'd15);

    // Input matrix receiver
    always_ff @(posedge clk) begin

        if (reset) begin

            matrix_a      <= '0;
            matrix_b      <= '0;

            input_word    <= 0;
            inputs_loaded <= 0;
            input_error   <= 0;
            draining      <= 0;

        end else begin

            input_error <= 0;

            // Accelerator has accepted matrices
            if (consume_inputs && inputs_loaded) begin

                inputs_loaded <= 0;
                input_word    <= 0;

            end

            // Receive one 32-bit word
            if (s_axis_tvalid && s_axis_tready) begin

                if (draining) begin

                    // Discard until packet ends
                    if (s_axis_tlast)
                        draining <= 0;

                end else begin

                    // First four words: Matrix A
                    if (input_word < 3'd4) begin

                        matrix_a[
                            int'(input_word[1:0])*32 +: 32
                        ] <= s_axis_tdata;

                    end else begin

                        // Next four words: Matrix B
                        matrix_b[
                            int'(input_word[1:0])*32 +: 32
                        ] <= s_axis_tdata;

                    end

                    // Final expected word
                    if (input_word == 3'd7) begin

                        input_word <= 0;

                        if (s_axis_tlast) begin

                            inputs_loaded <= 1;

                        end else begin

                            // Missing TLAST
                            input_error <= 1;
                            draining    <= 1;

                        end

                    end else if (s_axis_tlast) begin

                        // TLAST arrived too early
                        input_word  <= 0;
                        input_error <= 1;

                    end else begin

                        input_word <= input_word + 1'b1;

                    end
                end
            end
        end
    end

    // Output result transmitter
    always_ff @(posedge clk) begin

        if (reset) begin

            result_buffer  <= '0;
            output_word    <= 0;
            result_pending <= 0;

        end else begin

            // Capture completed matrix
            if (result_valid && !result_pending) begin

                result_buffer  <= matrix_c;
                output_word    <= 0;
                result_pending <= 1;

            end else if (
                m_axis_tvalid && m_axis_tready
            ) begin

                // Final output transfer
                if (output_word == 4'd15) begin

                    output_word    <= 0;
                    result_pending <= 0;

                end else begin

                    output_word <= output_word + 1'b1;

                end
            end
        end
    end

endmodule
