
module tb_axi_lite_slave;

    logic clk = 0;
    logic reset = 1;

    always #5 clk = ~clk;

    // Write address channel
    logic [3:0] s_axi_awaddr = 0;
    logic [2:0] s_axi_awprot = 0;
    logic s_axi_awvalid = 0;
    wire  s_axi_awready;

    // Write data channel
    logic [31:0] s_axi_wdata = 0;
    logic [3:0] s_axi_wstrb = 0;
    logic s_axi_wvalid = 0;
    wire  s_axi_wready;

    // Write response channel
    wire [1:0] s_axi_bresp;
    wire s_axi_bvalid;
    logic s_axi_bready = 0;

    // Read address channel
    logic [3:0] s_axi_araddr = 0;
    logic [2:0] s_axi_arprot = 0;
    logic s_axi_arvalid = 0;
    wire  s_axi_arready;

    // Read data channel
    wire [31:0] s_axi_rdata;
    wire [1:0] s_axi_rresp;
    wire s_axi_rvalid;
    logic s_axi_rready = 0;

    // Simulated accelerator signals
    wire start_pulse;
    logic can_start = 1;
    logic busy = 0;
    logic done_sticky = 0;
    logic inputs_loaded = 0;
    logic result_pending = 0;

    integer start_count;
    integer test_count = 0;

    // Device under test
    axi_lite_slave dut (.*);

    // Count accelerator START pulses
    always @(posedge clk) begin
        if (reset)
            start_count <= 0;
        else if (start_pulse)
            start_count <= start_count + 1;
    end

    // Send write address
    task automatic send_address(
        input logic [3:0] addr
    );
        @(negedge clk);

        s_axi_awaddr = addr;
        s_axi_awvalid = 1;

        do begin
            @(posedge clk);
        end while (!s_axi_awready);

        @(negedge clk);
        s_axi_awvalid = 0;
    endtask

    // Send write data
    task automatic send_data(
        input logic [31:0] data,
        input logic [3:0] strb
    );
        @(negedge clk);

        s_axi_wdata = data;
        s_axi_wstrb = strb;
        s_axi_wvalid = 1;

        do begin
            @(posedge clk);
        end while (!s_axi_wready);

        @(negedge clk);
        s_axi_wvalid = 0;
    endtask

    // Send address and data together
    task automatic send_both(
        input logic [3:0] addr,
        input logic [31:0] data,
        input logic [3:0] strb
    );
        @(negedge clk);

        s_axi_awaddr = addr;
        s_axi_awvalid = 1;

        s_axi_wdata = data;
        s_axi_wstrb = strb;
        s_axi_wvalid = 1;

        // Both channels should be ready
        // when starting from an idle interface
        @(posedge clk);

        if (!s_axi_awready || !s_axi_wready)
            $fatal(1, "Expected both channels ready");

        @(negedge clk);

        s_axi_awvalid = 0;
        s_axi_wvalid = 0;
    endtask

    // Verify write response and backpressure
    task automatic check_write_response(
        input logic [1:0] expected_resp
    );

        while (!s_axi_bvalid)
            @(negedge clk);

        // Delay accepting response
        repeat (3) begin
            @(negedge clk);

            if (!s_axi_bvalid)
                $fatal(1, "BVALID lost during stall");

            if (s_axi_bresp !== expected_resp)
                $fatal(1, "Incorrect write response");

            if (s_axi_awready || s_axi_wready)
                $fatal(1, "Unexpected write readiness");
        end

        s_axi_bready = 1;

        @(posedge clk);
        @(negedge clk);

        s_axi_bready = 0;

        if (s_axi_bvalid)
            $fatal(1, "Write response not cleared");

    endtask

    // Complete write transaction
    task automatic axi_write(
        input logic [3:0] addr,
        input logic [31:0] data,
        input logic [3:0] strb,
        input integer ordering,
        input logic [1:0] expected_resp,
        input integer expected_starts
    );

        case (ordering)

            0: begin
                // Address first
                send_address(addr);

                repeat (3) begin
                    @(negedge clk);
                    if (start_pulse || s_axi_bvalid)
                        $fatal(1, "Premature write");
                end

                send_data(data, strb);
            end

            1: begin
                // Data first
                send_data(data, strb);

                repeat (3) begin
                    @(negedge clk);
                    if (start_pulse || s_axi_bvalid)
                        $fatal(1, "Premature write");
                end

                send_address(addr);
            end

            2: begin
                // Address and data together
                send_both(addr, data, strb);
            end

            default:
                $fatal(1, "Invalid test ordering");

        endcase

        check_write_response(expected_resp);

        if (start_count != expected_starts)
            $fatal(1,
                "START count: expected %0d, got %0d",
                expected_starts, start_count);

        test_count = test_count + 1;

        $display("PASS: Write test %0d", test_count);

    endtask

    // Read register and verify backpressure
    task automatic axi_read(
        input logic [3:0] addr,
        input logic [31:0] expected_data,
        input logic [1:0] expected_resp,
        input logic change_status
    );

        @(negedge clk);

        s_axi_araddr = addr;
        s_axi_arvalid = 1;

        do begin
            @(posedge clk);
        end while (!s_axi_arready);

        @(negedge clk);

        s_axi_arvalid = 0;

        while (!s_axi_rvalid)
            @(negedge clk);

        // Change underlying status while the
        // read response is waiting
        if (change_status) begin
            busy = !busy;
            done_sticky = !done_sticky;
            inputs_loaded = !inputs_loaded;
            result_pending = !result_pending;
        end

        // Verify response remains stable
        repeat (3) begin
            @(negedge clk);

            if (!s_axi_rvalid)
                $fatal(1, "RVALID lost during stall");

            if (s_axi_rdata !== expected_data)
                $fatal(1, "Incorrect or unstable RDATA");

            if (s_axi_rresp !== expected_resp)
                $fatal(1, "Incorrect read response");

            if (s_axi_arready)
                $fatal(1, "Unexpected read readiness");
        end

        s_axi_rready = 1;

        @(posedge clk);
        @(negedge clk);

        s_axi_rready = 0;

        if (s_axi_rvalid)
            $fatal(1, "Read response not cleared");

        test_count = test_count + 1;

        $display("PASS: Read test %0d", test_count);

    endtask

    // Main test sequence
    initial begin

        $display("Starting AXI4-Lite verification");

        repeat (4) @(negedge clk);
        reset = 0;

        // Test 1: Address first
        axi_write(4'h0, 32'h1, 4'hF, 0, 2'b00, 1);

        // Test 2: Data first
        axi_write(4'h0, 32'h1, 4'hF, 1, 2'b00, 2);

        // Test 3: Both together
        axi_write(4'h0, 32'h1, 4'hF, 2, 2'b00, 3);

        // Test 4: Accelerator cannot start
        can_start = 0;

        axi_write(4'h0, 32'h1, 4'hF, 2, 2'b10, 3);

        can_start = 1;

        // Test 5: Invalid write address
        axi_write(4'h8, 32'h1, 4'hF, 2, 2'b10, 3);

        // Test 6: Byte strobe disabled
        axi_write(4'h0, 32'h1, 4'hE, 2, 2'b00, 3);

        // Test 7: Read STATUS
        busy = 1;
        done_sticky = 0;
        inputs_loaded = 1;
        result_pending = 1;

        axi_read(4'h4, 32'hD, 2'b00, 1'b1);

        // Test 8: Read updated STATUS
        axi_read(4'h4, 32'h2, 2'b00, 1'b0);

        // Test 9: Invalid read address
        axi_read(4'h8, 32'h0, 2'b10, 1'b0);

        $display("------------------------------");
        $display("ALL %0d AXI4-LITE TESTS PASSED",
                 test_count);
        $display("------------------------------");

        $finish;

    end

    // Simulation timeout
    initial begin
        #10000;
        $fatal(1, "Simulation timed out");
    end

endmodule
