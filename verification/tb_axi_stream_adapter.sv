
module tb_axi_stream_adapter;

    logic clk = 0;
    logic reset = 1;

    always #5 clk = ~clk;

    // AXI-Stream input signals
    logic [31:0] s_axis_tdata = 0;
    logic s_axis_tvalid = 0;
    wire  s_axis_tready;
    logic s_axis_tlast = 0;

    // AXI-Stream output signals
    wire [31:0] m_axis_tdata;
    wire m_axis_tvalid;
    logic m_axis_tready = 0;
    wire m_axis_tlast;

    // Accelerator input signals
    wire [127:0] matrix_a;
    wire [127:0] matrix_b;

    wire inputs_loaded;
    logic consume_inputs = 0;

    // Accelerator output signals
    logic [511:0] matrix_c = '0;
    logic result_valid = 0;

    wire result_pending;
    wire input_error;

    integer test_count = 0;

    localparam logic [127:0] EXPECTED_A =
        128'h100f0e0d_0c0b0a09_08070605_04030201;

    localparam logic [127:0] EXPECTED_B =
        128'h201f1e1d_1c1b1a19_18171615_14131211;

    // Device under test
    axi_stream_adapter dut (.*);

    // Generate a 32-bit input word
    function automatic logic [31:0] input_data(
        input integer index
    );
        return 32'h04030201 +
               32'h04040404 * 32'(index);
    endfunction

    // Report successful test
    task automatic pass(
        input string description
    );
        test_count = test_count + 1;

        $display("PASS %0d: %s",
                 test_count, description);
    endtask

    // Send one input word
    task automatic send_word(
        input logic [31:0] data,
        input logic last
    );

        @(negedge clk);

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

    // Send a complete input packet
    task automatic send_packet;

        for (integer i = 0; i < 8; i++) begin

            // Introduce gaps between transfers
            repeat (i % 3)
                @(negedge clk);

            send_word(input_data(i), i == 7);

            if (i != 7 && inputs_loaded)
                $fatal(1, "Inputs loaded too early");

            if (input_error)
                $fatal(1, "Unexpected input error");

        end

    endtask

    // Check stored matrices
    task automatic check_matrices;

        if (!inputs_loaded)
            $fatal(1, "Matrices not loaded");

        if (matrix_a !== EXPECTED_A)
            $fatal(1, "Matrix A incorrect");

        if (matrix_b !== EXPECTED_B)
            $fatal(1, "Matrix B incorrect");

    endtask

    // Simulate accelerator consuming input
    task automatic release_inputs;

        @(negedge clk);

        consume_inputs = 1;

        @(posedge clk);
        @(negedge clk);

        consume_inputs = 0;

        if (inputs_loaded)
            $fatal(1, "Inputs not released");

        if (!s_axis_tready)
            $fatal(1, "Input receiver not ready");

    endtask

    // Simulate a completed calculation
    task automatic load_result(
        input integer base_value
    );

        @(negedge clk);

        if (result_pending)
            $fatal(1, "Previous result still pending");

        for (integer i = 0; i < 16; i++) begin
            matrix_c[i*32 +: 32] =
                32'(base_value + i);
        end

        result_valid = 1;

        @(posedge clk);
        @(negedge clk);

        result_valid = 0;

        // Change accelerator output after capture
        // to verify the internal result buffer
        matrix_c = '0;

        if (!result_pending)
            $fatal(1, "Result not captured");

    endtask

    // Verify and receive all output words
    task automatic receive_result(
        input integer base_value
    );

        for (integer i = 0; i < 16; i++) begin

            // Apply backpressure at selected words
            if (i == 0 || i == 7 || i == 15) begin

                m_axis_tready = 0;

                repeat (3) begin

                    @(negedge clk);

                    if (!m_axis_tvalid)
                        $fatal(1,
                            "TVALID lost during stall");

                    if (m_axis_tdata !==
                        32'(base_value + i))
                        $fatal(1,
                            "TDATA changed during stall");

                    if (m_axis_tlast !== (i == 15))
                        $fatal(1,
                            "TLAST changed during stall");

                end

            end

            // Verify current output
            if (!m_axis_tvalid)
                $fatal(1, "Missing output word");

            if (m_axis_tdata !== 32'(base_value + i))
                $fatal(1,
                    "Output word %0d incorrect", i);

            if (m_axis_tlast !== (i == 15))
                $fatal(1, "Incorrect output TLAST");

            // Accept current result
            m_axis_tready = 1;

            @(posedge clk);
            @(negedge clk);

            m_axis_tready = 0;

        end

        if (result_pending || m_axis_tvalid)
            $fatal(1, "Output packet did not finish");

    endtask

    // Main test sequence
    initial begin

        $display("Starting AXI4-Stream verification");

        repeat (4) @(negedge clk);
        reset = 0;

        // TEST 1: Normal packet with VALID gaps

        send_packet();
        check_matrices();

        pass("Normal input packet and VALID gaps");

        // TEST 2: Input backpressure

        s_axis_tdata = input_data(0);
        s_axis_tvalid = 1;
        s_axis_tlast = 0;

        repeat (3) begin

            @(negedge clk);

            if (s_axis_tready)
                $fatal(1, "Unexpected input readiness");

            check_matrices();

        end

        pass("Input backpressure");

        // Release the previous matrices.
        // Sender continues holding the next word.

        release_inputs();

        // First word of the next packet transfers
        @(posedge clk);
        @(negedge clk);

        s_axis_tvalid = 0;

        // TEST 3: Complete the second packet

        for (integer i = 1; i < 8; i++)
            send_word(input_data(i), i == 7);

        check_matrices();

        pass("Repeated input packet");

        release_inputs();

        // TEST 4: Early TLAST

        send_word(32'h1, 0);
        send_word(32'h2, 0);
        send_word(32'h3, 1);

        if (!input_error || inputs_loaded)
            $fatal(1, "Early TLAST not rejected");

        pass("Early TLAST detection");

        // TEST 5: Missing TLAST

        for (integer i = 0; i < 8; i++)
            send_word(input_data(i), 0);

        if (!input_error || inputs_loaded)
            $fatal(1, "Missing TLAST not detected");

        // Extra words must be discarded
        send_word(32'hDEADBEEF, 0);
        send_word(32'hCAFEBABE, 1);

        if (inputs_loaded)
            $fatal(1, "Oversized packet accepted");

        pass("Missing TLAST and packet draining");

        // TEST 6: Recovery after malformed packet

        send_packet();
        check_matrices();

        pass("Recovery after malformed packet");

        release_inputs();

        // TEST 7: Output data and backpressure

        load_result(100);
        receive_result(100);

        pass("Output ordering, TLAST and backpressure");

        // TEST 8: Second output transaction

        load_result(200);
        receive_result(200);

        pass("Repeated output transaction");

        $display("--------------------------------");
        $display("ALL %0d AXI4-STREAM TESTS PASSED",
                 test_count);
        $display("--------------------------------");

        $finish;

    end

    // Prevent infinite simulation
    initial begin
        #20000;
        $fatal(1, "Simulation timed out");
    end

endmodule
