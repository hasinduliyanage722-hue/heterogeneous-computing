
module axi_lite_slave (
    input logic clk,
    input logic reset,

    // Write address channel
    input  logic [3:0] s_axi_awaddr,
    input  logic [2:0] s_axi_awprot,
    input  logic       s_axi_awvalid,
    output wire        s_axi_awready,

    // Write data channel
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0]  s_axi_wstrb,
    input  logic        s_axi_wvalid,
    output wire         s_axi_wready,

    // Write response channel
    output logic [1:0] s_axi_bresp,
    output logic       s_axi_bvalid,
    input  logic       s_axi_bready,

    // Read address channel
    input  logic [3:0] s_axi_araddr,
    input  logic [2:0] s_axi_arprot,
    input  logic       s_axi_arvalid,
    output wire        s_axi_arready,

    // Read data channel
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,

    // Accelerator control
    output logic start_pulse,
    input  logic can_start,

    // Accelerator status
    input logic busy,
    input logic done_sticky,
    input logic inputs_loaded,
    input logic result_pending
);

    localparam logic [3:0] CONTROL = 4'h0;
    localparam logic [3:0] STATUS  = 4'h4;

    localparam logic [1:0] OKAY   = 2'b00;
    localparam logic [1:0] SLVERR = 2'b10;

    // Temporary write address storage
    logic [3:0] aw_buffer;
    logic aw_pending;

    // Temporary write data storage
    logic [31:0] w_buffer;
    logic [3:0] wstrb_buffer;
    logic w_pending;

    // Ready signals
    assign s_axi_awready =
        !reset && !aw_pending && !s_axi_bvalid;

    assign s_axi_wready =
        !reset && !w_pending && !s_axi_bvalid;

    assign s_axi_arready =
        !reset && !s_axi_rvalid;

    // Write transaction controller
    always_ff @(posedge clk) begin

        if (reset) begin

            aw_buffer    <= '0;
            aw_pending   <= 0;

            w_buffer     <= '0;
            wstrb_buffer <= '0;
            w_pending    <= 0;

            s_axi_bvalid <= 0;
            s_axi_bresp  <= OKAY;

            start_pulse  <= 0;

        end else begin

            // START is a one-clock-cycle pulse
            start_pulse <= 0;

            // Capture write address
            if (s_axi_awvalid && s_axi_awready) begin
                aw_buffer  <= s_axi_awaddr;
                aw_pending <= 1;
            end

            // Capture write data
            if (s_axi_wvalid && s_axi_wready) begin
                w_buffer     <= s_axi_wdata;
                wstrb_buffer <= s_axi_wstrb;
                w_pending    <= 1;
            end

            // Execute when both have arrived
            if (aw_pending && w_pending &&
                !s_axi_bvalid) begin

                s_axi_bresp <= OKAY;

                case (aw_buffer)

                    CONTROL: begin

                        if (wstrb_buffer[0] &&
                            w_buffer[0]) begin

                            if (can_start)
                                start_pulse <= 1;
                            else
                                s_axi_bresp <= SLVERR;

                        end
                    end

                    default: begin
                        s_axi_bresp <= SLVERR;
                    end

                endcase

                aw_pending   <= 0;
                w_pending    <= 0;
                s_axi_bvalid <= 1;

            end

            // Complete write response handshake
            if (s_axi_bvalid && s_axi_bready)
                s_axi_bvalid <= 0;

        end
    end

    // Read transaction controller
    always_ff @(posedge clk) begin

        if (reset) begin

            s_axi_rdata  <= '0;
            s_axi_rresp  <= OKAY;
            s_axi_rvalid <= 0;

        end else begin

            if (s_axi_arvalid && s_axi_arready) begin

                s_axi_rresp <= OKAY;

                case (s_axi_araddr)

                    STATUS: begin

                        s_axi_rdata <= {
                            28'b0,
                            result_pending,
                            inputs_loaded,
                            done_sticky,
                            busy
                        };

                    end

                    default: begin
                        s_axi_rdata <= '0;
                        s_axi_rresp <= SLVERR;
                    end

                endcase

                s_axi_rvalid <= 1;

            end

            // Complete read response handshake
            if (s_axi_rvalid && s_axi_rready)
                s_axi_rvalid <= 0;

        end
    end

endmodule
