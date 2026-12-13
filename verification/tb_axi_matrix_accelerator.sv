
module tb_axi_matrix_accelerator;

    logic clk = 0;
    logic reset = 1;

    always #5 clk = ~clk;

    // AXI4-Lite write address
    logic [3:0] s_axi_awaddr = 0;
    logic [2:0] s_axi_awprot = 0;
    logic s_axi_awvalid = 0;
    wire s_axi_awready;

    // AXI4-Lite write data
    logic [31:0] s_axi_wdata = 0;
    logic [3:0] s_axi_wstrb = 0;
    logic s_axi_wvalid = 0;
    wire s_axi_wready;

    // AXI4-Lite write response
    wire [1:0] s_axi_bresp;
    wire s_axi_bvalid;
    logic s_axi_bready = 0;

    // AXI4-Lite read address
    logic [3:0] s_axi_araddr = 0;
    logic [2:0] s_axi_arprot = 0;
    logic s_axi_arvalid = 0;
    wire s_axi_arready;

    // AXI4-Lite read response
    wire [31:0] s_axi_rdata;
    wire [1:0] s_axi_rresp;
    wire s_axi_rvalid;
    logic s_axi_rready = 0;

    // AXI-Stream input
    logic [31:0] s_axis_tdata = 0;
    logic s_axis_tvalid = 0;
    wire s_axis_tready;
    logic s_axis_tlast = 0;

    // AXI-Stream output
    wire [31:0] m_axis_tdata;
    wire m_axis_tvalid;
    logic m_axis_tready = 0;
    wire m_axis_tlast;

    wire input_error;

    integer test_count = 0;

    logic [31:0] status;

    // First matrix pair
    localparam logic [127:0] A1 =
        128'h100f0e0d_0c0b0a09_08070605_04030201;

    localparam logic [127:0] B1 =
        128'h01020304_05060708_090a0b0c_0d0e0f10;

    // Second matrix pair
    // A2 is an identity matrix
    localparam logic [127:0] A2 =
        128'h01000000_00010000_00000100_00000001;

    localparam logic [127:0] B2 =
        128'h201f1e1d_1c1b1a19_18171615_14131211;

    // Complete accelerator system
    axi_matrix_accelerator dut (.*);

    // ------------------------------------
    // Report successful test
    // ------------------------------------

    task automatic pass(
        input string description
    );

        test_count = test_count + 1;

        $display("PASS %0d: %s",
                 test_count, description);

    endtask

    // ------------------------------------
    // AXI4-Lite START command
    // ------------------------------------

    task automatic start_accelerator(
        input logic [1:0] expected_response
    );

        s_axi_awaddr = 4'h0;
        s_axi_awvalid = 1;

        s_axi_wdata = 32'h1;
        s_axi_wstrb = 4'hF;
        s_axi_wvalid = 1;

        @(posedge clk);

        if (!s_axi_awready || !s_axi_wready)
            $fatal(1, "Write channels not ready");

        @(negedge clk);

        s_axi_awvalid = 0;
        s_axi_wvalid = 0;

        while (!s_axi_bvalid)
            @(negedge clk);

        if (s_axi_bresp !== expected_response)
            $fatal(1,
                "START response expected %b got %b",
                expected_response, s_axi_bresp);

        s_axi_bready = 1;

        @(posedge clk);
        @(negedge clk);

        s_axi_bready = 0;

    endtask

    // ------------------------------------
    // Read STATUS register
    // ------------------------------------

    
    
    task automatic read_status(
        output logic [31:0] value
    );

        // Allow previous signal changes to settle
        #1;

        // Verify that no earlier read is outstanding
        if (s_axi_rvalid)
            $fatal(1,
                "Pending read response before new request");

        if (!s_axi_arready)
            $fatal(1,
                "Address channel not ready before request");

        // Present the read address
        s_axi_araddr = 4'h4;
        s_axi_arvalid = 1;
        s_axi_rready = 0;

        // Address handshake
        @(posedge clk);
        #1;

        // Remove address request after handshake
        s_axi_arvalid = 0;

        // Our slave produces a registered response
        if (!s_axi_rvalid)
            $fatal(1, "Read response not generated");

        if (s_axi_rresp !== 2'b00)
            $fatal(1, "STATUS read failed");

        // Capture the response
        value = s_axi_rdata;

        // Prepare response acceptance
        @(negedge clk);
        s_axi_rready = 1;

        // Complete response handshake
        @(posedge clk);
        #1;

        if (s_axi_rvalid)
            $fatal(1, "Read response did not clear");

        @(negedge clk);
        s_axi_rready = 0;

    endtask



    // ------------------------------------
    // Check STATUS against expected value
    // ------------------------------------

    task automatic check_status(
        input logic [31:0] expected
    );

        logic [31:0] actual;

        read_status(actual);

        if (actual !== expected)
            $fatal(1,
                "STATUS expected %h got %h",
                expected, actual);

    endtask

    // ------------------------------------
    // Send one AXI-Stream word
    // ------------------------------------

    task automatic send_word(
        input logic [31:0] data,
        input logic last
    );

        s_axis_tdata = data;
        s_axis_tvalid = 1;
        s_axis_tlast = last;

        do begin
            @(posedge clk);
        end while (!s_axis_tready);

        @(negedge clk);

        s_axis_tvalid = 0;
        s_axis_tlast = 0;

    endtask

    // ------------------------------------
    // Send complete matrix pair
    // ------------------------------------

    task automatic send_matrices(
        input logic [127:0] a,
        input logic [127:0] b
    );

        // Matrix A: four transfers
        for (integer i = 0; i < 4; i++) begin

            send_word(a[i*32 +: 32], 0);

            if (input_error)
                $fatal(1, "Matrix A packet error");

        end

        // Matrix B: four transfers
        for (integer i = 0; i < 4; i++) begin

            send_word(b[i*32 +: 32], i == 3);

            if (input_error)
                $fatal(1, "Matrix B packet error");

        end

    endtask

    // ------------------------------------
    // Software reference calculation
    // ------------------------------------

    function automatic logic [31:0] expected_element(
        input logic [127:0] a,
        input logic [127:0] b,
        input integer row,
        input integer col
    );

        logic [31:0] sum;

        sum = 0;

        for (integer k = 0; k < 4; k++) begin

            sum = sum +
                32'(a[(row*4+k)*8 +: 8]) *
                32'(b[(k*4+col)*8 +: 8]);

        end

        return sum;

    endfunction

    // ------------------------------------
    // Poll until computation finishes
    // ------------------------------------

    task automatic wait_for_result;

        logic [31:0] current_status;

        for (integer i = 0; i < 50; i++) begin

            read_status(current_status);

            // DONE = 1
            // RESULT_PENDING = 1
            // BUSY = 0
            if (current_status[1] &&
                current_status[3] &&
                !current_status[0])
                return;

        end

        $fatal(1, "Calculation timed out");

    endtask

    // ------------------------------------
    // Receive and verify result matrix
    // ------------------------------------

    task automatic receive_matrix(
        input logic [127:0] a,
        input logic [127:0] b
    );

        logic [31:0] expected;

        for (integer i = 0; i < 16; i++) begin

            expected = expected_element(
                a, b, i/4, i%4
            );

            while (!m_axis_tvalid)
                @(negedge clk);

            // Apply output backpressure
            if (i == 0 || i == 7 || i == 15) begin

                m_axis_tready = 0;

                repeat (3) begin

                    @(negedge clk);

                    if (!m_axis_tvalid)
                        $fatal(1,
                            "TVALID lost during stall");

                    if (m_axis_tdata !== expected)
                        $fatal(1,
                            "TDATA changed during stall");

                    if (m_axis_tlast !== (i == 15))
                        $fatal(1,
                            "TLAST incorrect during stall");

                end

            end

            // Compare FPGA result with reference
            if (m_axis_tdata !== expected)
                $fatal(1,
                    "C[%0d][%0d]: expected %0d got %0d",
                    i/4, i%4,
                    expected, m_axis_tdata);

            if (m_axis_tlast !== (i == 15))
                $fatal(1, "Incorrect output TLAST");

            $display(
                "C[%0d][%0d] = %0d (correct)",
                i/4, i%4, m_axis_tdata
            );

            m_axis_tready = 1;

            @(posedge clk);
            @(negedge clk);

            m_axis_tready = 0;

        end

        if (m_axis_tvalid)
            $fatal(1, "Unexpected extra output");

    endtask

    // ------------------------------------
    // Main test sequence
    // ------------------------------------

    initial begin

        $display(
            "Starting integrated AXI verification"
        );

        repeat (4) @(negedge clk);
        reset = 0;

        // TEST 1: Reset and invalid START

        check_status(32'h0);

        start_accelerator(2'b10);

        pass("Reset status and invalid START");

        // TEST 2: Malformed packet

        send_word(32'h12345678, 1);

        if (!input_error)
            $fatal(1, "Malformed packet accepted");

        check_status(32'h0);

        pass("Malformed packet rejection");

        // TEST 3: First matrix pair

        send_matrices(A1, B1);

        check_status(32'h4);

        start_accelerator(2'b00);

        pass("Matrix loading and START");

        // TEST 4: Load next pair during computation

        send_matrices(A2, B2);

        // BUSY and INPUTS_LOADED should both
        // be high at this point.
        check_status(32'h5);

        pass("Overlapped input transfer");

        // Wait for first calculation
        wait_for_result();

        // DONE + INPUTS_LOADED + RESULT_PENDING
        check_status(32'hE);

        // TEST 5: Prevent result overwrite

        start_accelerator(2'b10);

        check_status(32'hE);

        pass("Previous result protected");

        // TEST 6: Verify first multiplication

        $display("First result matrix:");

        receive_matrix(A1, B1);

        pass("First matrix multiplication");

        // TEST 7: Sticky DONE

        // DONE + INPUTS_LOADED
        check_status(32'h6);

        repeat (10) @(negedge clk);

        check_status(32'h6);

        pass("Sticky DONE retained");

        // TEST 8: Second calculation

        start_accelerator(2'b00);

        // BUSY, previous DONE cleared
        read_status(status);

        if (!status[0] || status[1])
            $fatal(1, "Incorrect new START status");

        wait_for_result();

        check_status(32'hA);

        $display("Second result matrix:");

        receive_matrix(A2, B2);

        check_status(32'h2);

        pass("Second calculation and DONE clearing");

                // TEST 9: Zero matrix

        send_matrices(128'b0, B1);

        start_accelerator(2'b00);

        wait_for_result();

        $display("Zero result matrix:");

        receive_matrix(128'b0, B1);

        // NEW DEBUG MESSAGES
        $display("DEBUG: Final matrix received");
        $display("DEBUG: Reading final STATUS");

        check_status(32'h2);

        // NEW DEBUG MESSAGE
        $display("DEBUG: Final STATUS verified");

        pass("Zero matrix and repeated operation");

        $display("--------------------------------");
        $display(
            "ALL %0d INTEGRATED AXI TESTS PASSED",
            test_count
        );
        $display("--------------------------------");

        $finish;

    end

    // Simulation timeout
    initial begin

        #50000;

        $fatal(1, "Simulation timed out");

    end

endmodule
