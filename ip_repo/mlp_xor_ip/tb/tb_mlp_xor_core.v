`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Testbench : tb_mlp_xor_core (Unit Testbench for inner core mlp_xor_core.v)
// Desc      : Direct RTL verification of mlp_xor_core without AXI4-Lite wrapper:
//             1) 4x XOR cases  (bit-exact vs Python Golden Model)
//             2) 4x XNOR cases (dynamic weight update, bit-exact vs Python)
//             3) Corner case   (ReLU negative clipping + INT8 +127 saturation)
//             4) Control test  (soft_rst mid-computation + clean recovery)
//             Total: 11 self-checking assertions (pass_cnt 0 -> 11, err_cnt = 0)
////////////////////////////////////////////////////////////////////////////////

module tb_mlp_xor_core;

    `include "tb_vectors.vh"

    reg               clk      = 1'b0;
    reg               rst_n    = 1'b0;
    reg               soft_rst = 1'b0;
    reg               start    = 1'b0;

    reg  [3:0]        shift_l1 = 4'd5;
    reg  [3:0]        shift_l2 = 4'd5;

    reg  signed [7:0] x0 = 8'sd0, x1 = 8'sd0;
    reg  signed [7:0] w1_00 = 8'sd0, w1_01 = 8'sd0;
    reg  signed [7:0] w1_10 = 8'sd0, w1_11 = 8'sd0;
    reg  signed [7:0] w1_20 = 8'sd0, w1_21 = 8'sd0;
    reg  signed [7:0] w1_30 = 8'sd0, w1_31 = 8'sd0;
    reg  signed [7:0] b1_0  = 8'sd0, b1_1  = 8'sd0, b1_2 = 8'sd0, b1_3 = 8'sd0;
    reg  signed [7:0] w2_0  = 8'sd0, w2_1  = 8'sd0, w2_2 = 8'sd0, w2_3 = 8'sd0;
    reg  signed [7:0] b2    = 8'sd0;

    wire               busy;
    wire               done;
    wire               y_pred;
    wire signed [15:0] y_logit;
    wire signed [7:0]  h0, h1, h2, h3;
    wire [31:0]        cycle_count;

    // Waveform status monitors (ASCII case label + pass/error counters)
    reg  [8*10-1:0]    tb_case  = "RESET     ";
    reg  [7:0]         pass_cnt = 8'd0;
    reg  [7:0]         err_cnt  = 8'd0;

    // 100 MHz clock (10 ns period)
    always #5 clk = ~clk;

    mlp_xor_core dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .soft_rst    (soft_rst),
        .start       (start),
        .shift_l1    (shift_l1),
        .shift_l2    (shift_l2),
        .x0          (x0),
        .x1          (x1),
        .w1_00       (w1_00), .w1_01 (w1_01),
        .w1_10       (w1_10), .w1_11 (w1_11),
        .w1_20       (w1_20), .w1_21 (w1_21),
        .w1_30       (w1_30), .w1_31 (w1_31),
        .b1_0        (b1_0),  .b1_1  (b1_1),  .b1_2 (b1_2), .b1_3 (b1_3),
        .w2_0        (w2_0),  .w2_1  (w2_1),  .w2_2 (w2_2), .w2_3 (w2_3),
        .b2          (b2),
        .busy        (busy),
        .done        (done),
        .y_pred      (y_pred),
        .y_logit     (y_logit),
        .h0          (h0), .h1 (h1), .h2 (h2), .h3 (h3),
        .cycle_count (cycle_count)
    );

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task load_packed_model;
        input [31:0] cfg;
        input [31:0] w1_01_p;
        input [31:0] w1_23_p;
        input [31:0] b1_p;
        input [31:0] w2_p;
        input [31:0] b2_p;
        begin
            shift_l1 = cfg[3:0];
            shift_l2 = cfg[7:4];
            w1_00 = w1_01_p[7:0];   w1_01 = w1_01_p[15:8];
            w1_10 = w1_01_p[23:16]; w1_11 = w1_01_p[31:24];
            w1_20 = w1_23_p[7:0];   w1_21 = w1_23_p[15:8];
            w1_30 = w1_23_p[23:16]; w1_31 = w1_23_p[31:24];
            b1_0  = b1_p[7:0];      b1_1  = b1_p[15:8];
            b1_2  = b1_p[23:16];    b1_3  = b1_p[31:24];
            w2_0  = w2_p[7:0];      w2_1  = w2_p[15:8];
            w2_2  = w2_p[23:16];    w2_3  = w2_p[31:24];
            b2    = b2_p[7:0];
        end
    endtask

    task run_core_case;
        input [31:0]        in_word;
        input [31:0]        exp_hidden;
        input signed [15:0] exp_logit;
        input               exp_y;
        input [8*10-1:0]    case_tag;
        reg [31:0]          got_hid;
        begin
            @(posedge clk);
            tb_case <= case_tag;
            x0      <= in_word[7:0];
            x1      <= in_word[15:8];
            start   <= 1'b1;
            @(posedge clk);
            start   <= 1'b0;

            // Wait until core latches start (busy=1, done=0), then wait for done=1
            wait (busy === 1'b1);
            wait (done === 1'b1);
            @(posedge clk);

            got_hid = {h3, h2, h1, h0};
            if (y_pred !== exp_y || y_logit !== exp_logit || got_hid !== exp_hidden || cycle_count !== 32'd11) begin
                $display("[FAIL] %0s | y=%0d(exp %0d) | logit=%0d(exp %0d) | hid=[%0d,%0d,%0d,%0d](exp 0x%08X) | cyc=%0d",
                         case_tag, y_pred, exp_y, y_logit, exp_logit, h0, h1, h2, h3, exp_hidden, cycle_count);
                err_cnt <= err_cnt + 8'd1;
            end else begin
                $display("[PASS] %0s | y=%0d | logit=%0d | hid=[%0d,%0d,%0d,%0d] | cyc=%0d",
                         case_tag, y_pred, y_logit, h0, h1, h2, h3, cycle_count);
                pass_cnt <= pass_cnt + 8'd1;
            end
            repeat (4) @(posedge clk);
        end
    endtask

    initial begin
        $display("======================================================================");
        $display("  UNIT TB: mlp_xor_core (Direct Core Verification - No AXI Wrapper)");
        $display("======================================================================");

        // Reset
        tb_case = "RESET     ";
        rst_n   = 1'b0;
        repeat (5) @(posedge clk);
        rst_n   = 1'b1;
        repeat (3) @(posedge clk);

        // 1. Test XOR (4 cases)
        $display("--- [1] Testing XOR Model (4 cases) ---");
        load_packed_model(XOR_CFG, XOR_W1_01, XOR_W1_23, XOR_B1, XOR_W2, XOR_B2);
        run_core_case(XOR_IN_0, XOR_EXP_H_0, XOR_EXP_L_0, XOR_EXP_Y_0, "XOR (0,0) ");
        run_core_case(XOR_IN_1, XOR_EXP_H_1, XOR_EXP_L_1, XOR_EXP_Y_1, "XOR (0,1) ");
        run_core_case(XOR_IN_2, XOR_EXP_H_2, XOR_EXP_L_2, XOR_EXP_Y_2, "XOR (1,0) ");
        run_core_case(XOR_IN_3, XOR_EXP_H_3, XOR_EXP_L_3, XOR_EXP_Y_3, "XOR (1,1) ");

        // 2. Test XNOR (4 cases - dynamic weight update)
        $display("--- [2] Testing XNOR Model (4 cases - Dynamic Weights) ---");
        load_packed_model(XNOR_CFG, XNOR_W1_01, XNOR_W1_23, XNOR_B1, XNOR_W2, XNOR_B2);
        run_core_case(XNOR_IN_0, XNOR_EXP_H_0, XNOR_EXP_L_0, XNOR_EXP_Y_0, "XNOR(0,0) ");
        run_core_case(XNOR_IN_1, XNOR_EXP_H_1, XNOR_EXP_L_1, XNOR_EXP_Y_1, "XNOR(0,1) ");
        run_core_case(XNOR_IN_2, XNOR_EXP_H_2, XNOR_EXP_L_2, XNOR_EXP_Y_2, "XNOR(1,0) ");
        run_core_case(XNOR_IN_3, XNOR_EXP_H_3, XNOR_EXP_L_3, XNOR_EXP_Y_3, "XNOR(1,1) ");

        // 3. Corner Case: ReLU negative clipping & INT8 (+127) saturation
        $display("--- [3] Corner Case: ReLU Clipping & +127 Saturation ---");
        shift_l1 = 4'd5; shift_l2 = 4'd5;
        w1_00 =  8'sd127; w1_01 =  8'sd127; b1_0 =  8'sd127; // acc1=36322 >>5 = 1135 -> sat 127
        w1_10 = -8'sd128; w1_11 = -8'sd128; b1_1 = -8'sd128; // acc1 < 0 -> ReLU 0
        w1_20 =  8'sd0;   w1_21 =  8'sd0;   b1_2 =  8'sd0;
        w1_30 =  8'sd0;   w1_31 =  8'sd0;   b1_3 =  8'sd0;
        w2_0  =  8'sd32;  w2_1  =  8'sd0;   w2_2 =  8'sd0;   w2_3 = 8'sd0; b2 = 8'sd0;
        run_core_case(32'h0000_7F7F, 32'h0000_007F, 16'sd127, 1'b1, "ReLU+SAT  ");

        // 4. Control Test: soft_rst mid-inference + recovery
        $display("--- [4] Control Test: soft_rst Mid-Inference & Recovery ---");
        load_packed_model(XOR_CFG, XOR_W1_01, XOR_W1_23, XOR_B1, XOR_W2, XOR_B2);
        @(posedge clk);
        tb_case <= "SOFT_RST  ";
        x0      <= XOR_IN_1[7:0];
        x1      <= XOR_IN_1[15:8];
        start   <= 1'b1;
        @(posedge clk);
        start   <= 1'b0;
        repeat (4) @(posedge clk); // mid-pipeline while busy=1
        if (busy !== 1'b1) begin
            $display("[FAIL] Expected busy=1 before soft_rst");
            err_cnt <= err_cnt + 8'd1;
        end
        soft_rst <= 1'b1;
        @(posedge clk);
        soft_rst <= 1'b0;
        @(posedge clk);
        if (busy !== 1'b0 || done !== 1'b0 || y_logit !== 16'sd0 || cycle_count !== 32'd0) begin
            $display("[FAIL] soft_rst did not clear core state (busy=%0d done=%0d logit=%0d cyc=%0d)",
                     busy, done, y_logit, cycle_count);
            err_cnt <= err_cnt + 8'd1;
        end else begin
            $display("[PASS] SOFT_RST   | Mid-inference abort cleared FSM & outputs cleanly");
            pass_cnt <= pass_cnt + 8'd1;
        end
        repeat (4) @(posedge clk);

        // Verify clean recovery right after soft_rst
        run_core_case(XOR_IN_1, XOR_EXP_H_1, XOR_EXP_L_1, XOR_EXP_Y_1, "RECOVER   ");

        // Extra trailing cycles so final waveform values are clearly visible
        repeat (12) @(posedge clk);

        $display("======================================================================");
        if (err_cnt == 8'd0 && pass_cnt == 8'd11)
            $display("  ALL CORE UNIT TESTS PASSED (%0d/11 checks, 0 errors)!", pass_cnt);
        else
            $display("  CORE UNIT TESTS FAILED (pass=%0d, err=%0d)!", pass_cnt, err_cnt);
        $display("======================================================================");
        $finish;
    end

endmodule
