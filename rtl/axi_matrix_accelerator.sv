
module axi_matrix_accelerator (
    input logic clk,
    input logic reset,

    // AXI4-Lite write address channel
    input  logic [3:0] s_axi_awaddr,
    input  logic [2:0] s_axi_awprot,
    input  logic       s_axi_awvalid,
    output wire        s_axi_awready,

    // AXI4-Lite write data channel
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0]  s_axi_wstrb,
    input  logic        s_axi_wvalid,
    output wire         s_axi_wready,

    // AXI4-Lite write response channel
    output wire [1:0] s_axi_bresp,
    output wire       s_axi_bvalid,
    input  logic      s_axi_bready,

    // AXI4-Lite read address channel
    input  logic [3:0] s_axi_araddr,
    input  logic [2:0] s_axi_arprot,
    input  logic       s_axi_arvalid,
    output wire        s_axi_arready,

    // AXI4-Lite read data channel
    output wire [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output wire        s_axi_rvalid,
    input  logic       s_axi_rready,

    // AXI4-Stream input
    input  logic [31:0] s_axis_tdata,
    input  logic        s_axis_tvalid,
    output wire         s_axis_tready,
    input  logic        s_axis_tlast,

    // AXI4-Stream output
    output wire [31:0] m_axis_tdata,
    output wire        m_axis_tvalid,
    input  logic       m_axis_tready,
    output wire        m_axis_tlast,

    // Debug signal for malformed packets
    output wire input_error
);

    // Internal matrix connections
    wire [127:0] matrix_a;
    wire [127:0] matrix_b;
    wire [511:0] matrix_c;

    // Control signals
    wire start_pulse;
    wire can_start;
    wire consume_inputs;

    // Accelerator status
    wire core_busy;
    wire core_done;

    wire inputs_loaded;
    wire result_pending;

    logic done_sticky;

    wire status_busy;
    wire status_done;

    // -----------------------------------
    // Integration control logic
    // -----------------------------------

    assign can_start =
        !reset &&
        inputs_loaded &&
        !core_busy &&
        !core_done &&
        !result_pending &&
        !start_pulse;

    // Release input buffers at the same
    // edge the accelerator accepts START
    assign consume_inputs =
        start_pulse && !core_busy && !reset;

    // Report busy from START acceptance
    // until the result is captured
    assign status_busy =
        start_pulse || core_busy || core_done;

    // Hide previous completion during
    // the launch of a new calculation
    assign status_done =
        done_sticky && !start_pulse;

    // Remember calculation completion
    always_ff @(posedge clk) begin

        if (reset) begin

            done_sticky <= 0;

        end else begin

            if (consume_inputs)
                done_sticky <= 0;

            else if (core_done)
                done_sticky <= 1;

        end

    end

    // -----------------------------------
    // AXI4-Lite control interface
    // -----------------------------------

    axi_lite_slave control_inst (

        .clk(clk),
        .reset(reset),

        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awprot(s_axi_awprot),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),

        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),

        .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),

        .s_axi_araddr(s_axi_araddr),
        .s_axi_arprot(s_axi_arprot),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),

        .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready),

        .start_pulse(start_pulse),
        .can_start(can_start),

        .busy(status_busy),
        .done_sticky(status_done),
        .inputs_loaded(inputs_loaded),
        .result_pending(result_pending)

    );

    // -----------------------------------
    // AXI4-Stream data interface
    // -----------------------------------

    axi_stream_adapter stream_inst (

        .clk(clk),
        .reset(reset),

        .s_axis_tdata(s_axis_tdata),
        .s_axis_tvalid(s_axis_tvalid),
        .s_axis_tready(s_axis_tready),
        .s_axis_tlast(s_axis_tlast),

        .m_axis_tdata(m_axis_tdata),
        .m_axis_tvalid(m_axis_tvalid),
        .m_axis_tready(m_axis_tready),
        .m_axis_tlast(m_axis_tlast),

        .matrix_a(matrix_a),
        .matrix_b(matrix_b),

        .inputs_loaded(inputs_loaded),
        .consume_inputs(consume_inputs),

        .matrix_c(matrix_c),
        .result_valid(core_done),
        .result_pending(result_pending),

        .input_error(input_error)

    );

    // -----------------------------------
    // Existing Day 2 matrix accelerator
    // -----------------------------------

    matrix_accelerator #(
        .N(4)
    ) accelerator_inst (

        .clk(clk),
        .reset(reset),

        .start(consume_inputs),

        .matrix_a(matrix_a),
        .matrix_b(matrix_b),

        .busy(core_busy),
        .done(core_done),

        .matrix_c(matrix_c)

    );

endmodule
