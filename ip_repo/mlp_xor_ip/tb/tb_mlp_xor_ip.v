`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Testbench : tb_mlp_xor_ip (Full AXI4-Lite IP Verification)
// Desc      : Complete AXI4-Lite verification of mlp_xor_ip_v1_0 against
//             Python Golden Model:
//             1) IP_ID & reset status verification (0x4D58 = "MX")
//             2) Write + full 6-register readback verification for XOR weights
//             3) 4x XOR inferences via AXI4-Lite (bit-exact y, logit, hidden, cyc=11)
//             4) Dynamic reload XNOR weights without reset + 6-register readback
//             5) 4x XNOR inferences via AXI4-Lite (bit-exact vs Python Golden)
//             6) AXI4-Lite SOFT_RST (REG_CTRL=0x02) mid-inference & clean recovery
//             Total: 13 self-checking assertions (pass_cnt 0 -> 13, err_cnt = 0)
////////////////////////////////////////////////////////////////////////////////

module tb_mlp_xor_ip;

    `include "tb_vectors.vh"

    localparam [5:0]
        ADDR_CTRL   = 6'h00,
        ADDR_STATUS = 6'h04,
        ADDR_CONFIG = 6'h08,
        ADDR_INPUT  = 6'h0C,
        ADDR_W1_01  = 6'h10,
        ADDR_W1_23  = 6'h14,
        ADDR_B1     = 6'h18,
        ADDR_W2     = 6'h1C,
        ADDR_B2     = 6'h20,
        ADDR_OUTPUT = 6'h24,
        ADDR_HIDDEN = 6'h28,
        ADDR_CYCLES = 6'h2C;

    reg         aclk    = 1'b0;
    reg         aresetn = 1'b0;

    reg  [5:0]  awaddr  = 6'd0;
    reg  [2:0]  awprot  = 3'd0;
    reg         awvalid = 1'b0;
    wire        awready;

    reg  [31:0] wdata   = 32'd0;
    reg  [3:0]  wstrb   = 4'hF;
    reg         wvalid  = 1'b0;
    wire        wready;

    wire [1:0]  bresp;
    wire        bvalid;
    reg         bready  = 1'b0;

    reg  [5:0]  araddr  = 6'd0;
    reg  [2:0]  arprot  = 3'd0;
    reg         arvalid = 1'b0;
    wire        arready;

    wire [31:0] rdata;
    wire [1:0]  rresp;
    wire        rvalid;
    reg         rready  = 1'b0;

    // Waveform status monitors (ASCII phase label + pass/error counters)
    reg  [8*10-1:0] tb_phase = "RESET     ";
    reg  [7:0]      pass_cnt = 8'd0;
    reg  [7:0]      err_cnt  = 8'd0;

    // 100 MHz AXI clock (10 ns period)
    always #5 aclk = ~aclk;

    mlp_xor_ip_v1_0 dut (
        .s_axi_aclk    (aclk),
        .s_axi_aresetn (aresetn),
        .s_axi_awaddr  (awaddr),
        .s_axi_awprot  (awprot),
        .s_axi_awvalid (awvalid),
        .s_axi_awready (awready),
        .s_axi_wdata   (wdata),
        .s_axi_wstrb   (wstrb),
        .s_axi_wvalid  (wvalid),
        .s_axi_wready  (wready),
        .s_axi_bresp   (bresp),
        .s_axi_bvalid  (bvalid),
        .s_axi_bready  (bready),
        .s_axi_araddr  (araddr),
        .s_axi_arprot  (arprot),
        .s_axi_arvalid (arvalid),
        .s_axi_arready (arready),
        .s_axi_rdata   (rdata),
        .s_axi_rresp   (rresp),
        .s_axi_rvalid  (rvalid),
        .s_axi_rready  (rready)
    );

    // -------------------------------------------------------------------------
    // AXI4-Lite Write / Read Tasks (with BRESP / RRESP protocol verification)
    // -------------------------------------------------------------------------
    task axi_write;
        input [5:0]  addr;
        input [31:0] data;
        begin
            @(posedge aclk);
            awaddr  <= addr;
            awvalid <= 1'b1;
            wdata   <= data;
            wstrb   <= 4'hF;
            wvalid  <= 1'b1;
            bready  <= 1'b1;

            wait (awready && wready);
            @(posedge aclk);
            awvalid <= 1'b0;
            wvalid  <= 1'b0;

            wait (bvalid);
            if (bresp !== 2'b00) begin
                $display("[FAIL] AXI BRESP error at 0x%02X: bresp=%b", addr, bresp);
                err_cnt <= err_cnt + 8'd1;
            end
            @(posedge aclk);
            bready  <= 1'b0;
        end
    endtask

    task axi_read;
        input  [5:0]  addr;
        output [31:0] data;
        begin
            @(posedge aclk);
            araddr  <= addr;
            arvalid <= 1'b1;
            rready  <= 1'b1;

            wait (arready);
            @(posedge aclk);
            arvalid <= 1'b0;

            wait (rvalid);
            data = rdata;
            if (rresp !== 2'b00) begin
                $display("[FAIL] AXI RRESP error at 0x%02X: rresp=%b", addr, rresp);
                err_cnt <= err_cnt + 8'd1;
            end
            @(posedge aclk);
            rready  <= 1'b0;
        end
    endtask

    // Write all 6 model registers via AXI4-Lite and verify 100% readback match
    task load_and_verify_model;
        input [31:0]     cfg;
        input [31:0]     w1_01;
        input [31:0]     w1_23;
        input [31:0]     b1;
        input [31:0]     w2;
        input [31:0]     b2;
        input [8*10-1:0] phase_tag;
        reg [31:0]       rb0, rb1, rb2, rb3, rb4, rb5;
        begin
            tb_phase = phase_tag;
            axi_write(ADDR_CONFIG, cfg);
            axi_write(ADDR_W1_01,  w1_01);
            axi_write(ADDR_W1_23,  w1_23);
            axi_write(ADDR_B1,     b1);
            axi_write(ADDR_W2,     w2);
            axi_write(ADDR_B2,     b2);

            axi_read(ADDR_CONFIG, rb0);
            axi_read(ADDR_W1_01,  rb1);
            axi_read(ADDR_W1_23,  rb2);
            axi_read(ADDR_B1,     rb3);
            axi_read(ADDR_W2,     rb4);
            axi_read(ADDR_B2,     rb5);

            if (rb0 !== cfg || rb1 !== w1_01 || rb2 !== w1_23 ||
                rb3 !== b1  || rb4 !== w2    || (rb5 & 32'hFF) !== (b2 & 32'hFF)) begin
                $display("[FAIL] %0s | AXI 6-register readback mismatch!", phase_tag);
                err_cnt <= err_cnt + 8'd1;
            end else begin
                $display("[PASS] %0s | 6 AXI weight/config registers written & verified (W1_01=0x%08X)",
                         phase_tag, rb1);
                pass_cnt <= pass_cnt + 8'd1;
            end
        end
    endtask

    task run_and_check;
        input [31:0]        in_word;
        input [31:0]        exp_hidden;
        input signed [15:0] exp_logit;
        input               exp_y;
        input [8*10-1:0]    phase_tag;
        reg [31:0]          st, out_r, hid_r, cyc_r;
        reg signed [15:0]   got_logit;
        reg                 got_y;
        begin
            tb_phase = phase_tag;
            axi_write(ADDR_INPUT, in_word);
            axi_write(ADDR_CTRL,  32'h0000_0001); // START

            st = 32'd0;
            while (st[0] == 1'b0) begin
                axi_read(ADDR_STATUS, st);
            end

            axi_read(ADDR_OUTPUT, out_r);
            axi_read(ADDR_HIDDEN, hid_r);
            axi_read(ADDR_CYCLES, cyc_r);

            got_y     = out_r[0];
            got_logit = out_r[31:16];

            if (got_y !== exp_y || got_logit !== exp_logit || hid_r !== exp_hidden || cyc_r !== 32'd11) begin
                $display("[FAIL] %0s | got_y=%0d(exp %0d) | got_logit=%0d(exp %0d) | hid=0x%08X(exp 0x%08X) | cyc=%0d",
                         phase_tag, got_y, exp_y, got_logit, exp_logit, hid_r, exp_hidden, cyc_r);
                err_cnt <= err_cnt + 8'd1;
            end else begin
                $display("[PASS] %0s | y=%0d | logit=%0d | hid=0x%08X | core_cycles=%0d",
                         phase_tag, got_y, got_logit, hid_r, cyc_r);
                pass_cnt <= pass_cnt + 8'd1;
            end
            repeat (3) @(posedge aclk);
        end
    endtask

    reg [31:0] rd_val, cyc_val;

    initial begin
        $display("======================================================================");
        $display("  TB: mlp_xor_ip_v1_0 Full AXI4-Lite Verification (13 checks)");
        $display("======================================================================");

        // Reset
        tb_phase = "RESET     ";
        aresetn  = 1'b0;
        repeat (6) @(posedge aclk);
        aresetn  = 1'b1;
        repeat (3) @(posedge aclk);

        // 1. Verify IP_ID & clean reset status
        tb_phase = "CHK_ID    ";
        axi_read(ADDR_STATUS, rd_val);
        if (rd_val[31:16] !== 16'h4D58 || rd_val[1:0] !== 2'b00) begin
            $display("[FAIL] CHK_ID     | STATUS=0x%08X (expected 0x4D580000)", rd_val);
            err_cnt <= err_cnt + 8'd1;
        end else begin
            $display("[PASS] CHK_ID     | IP_ID=0x%04X (MX), BUSY=0, DONE=0", rd_val[31:16]);
            pass_cnt <= pass_cnt + 8'd1;
        end
        repeat (3) @(posedge aclk);

        // 2. Load XOR weights via AXI4-Lite & verify all 6 registers
        $display("--- [1] Loading & Verifying XOR Weights via AXI4-Lite ---");
        load_and_verify_model(XOR_CFG, XOR_W1_01, XOR_W1_23, XOR_B1, XOR_W2, XOR_B2, "LOAD_XOR  ");

        // 3. Run all 4 XOR cases
        run_and_check(XOR_IN_0, XOR_EXP_H_0, XOR_EXP_L_0, XOR_EXP_Y_0, "XOR (0,0) ");
        run_and_check(XOR_IN_1, XOR_EXP_H_1, XOR_EXP_L_1, XOR_EXP_Y_1, "XOR (0,1) ");
        run_and_check(XOR_IN_2, XOR_EXP_H_2, XOR_EXP_L_2, XOR_EXP_Y_2, "XOR (1,0) ");
        run_and_check(XOR_IN_3, XOR_EXP_H_3, XOR_EXP_L_3, XOR_EXP_Y_3, "XOR (1,1) ");

        // 4. Dynamic reload XNOR weights without resetting IP + verify all 6 registers
        $display("--- [2] Dynamic Reload XNOR Weights via AXI4-Lite (No Reset) ---");
        load_and_verify_model(XNOR_CFG, XNOR_W1_01, XNOR_W1_23, XNOR_B1, XNOR_W2, XNOR_B2, "LOAD_XNOR ");

        // 5. Run all 4 XNOR cases
        run_and_check(XNOR_IN_0, XNOR_EXP_H_0, XNOR_EXP_L_0, XNOR_EXP_Y_0, "XNOR(0,0) ");
        run_and_check(XNOR_IN_1, XNOR_EXP_H_1, XNOR_EXP_L_1, XNOR_EXP_Y_1, "XNOR(0,1) ");
        run_and_check(XNOR_IN_2, XNOR_EXP_H_2, XNOR_EXP_L_2, XNOR_EXP_Y_2, "XNOR(1,0) ");
        run_and_check(XNOR_IN_3, XNOR_EXP_H_3, XNOR_EXP_L_3, XNOR_EXP_Y_3, "XNOR(1,1) ");

        // 6. AXI4-Lite SOFT_RST mid-inference (proves REG_CTRL[1] clears core while preserving weights)
        $display("--- [3] AXI4-Lite SOFT_RST Mid-Inference & Weight Retention Recovery ---");
        tb_phase = "AXI_SRST  ";
        axi_write(ADDR_INPUT, XNOR_IN_3);
        axi_write(ADDR_CTRL,  32'h0000_0001); // START (core now busy for 11 cycles)
        axi_write(ADDR_CTRL,  32'h0000_0002); // SOFT_RST while busy=1
        axi_read(ADDR_STATUS, rd_val);
        axi_read(ADDR_CYCLES, cyc_val);
        if (rd_val[31:16] !== 16'h4D58 || rd_val[1:0] !== 2'b00 || cyc_val !== 32'd0) begin
            $display("[FAIL] AXI_SRST   | STATUS=0x%08X, CYCLES=%0d", rd_val, cyc_val);
            err_cnt <= err_cnt + 8'd1;
        end else begin
            $display("[PASS] AXI_SRST   | Core reset cleanly via REG_CTRL[1] (BUSY=0, DONE=0, CYC=0)");
            pass_cnt <= pass_cnt + 8'd1;
        end
        repeat (3) @(posedge aclk);

        // Run XNOR(1,1) again WITHOUT reloading weights to prove registers survived SOFT_RST
        run_and_check(XNOR_IN_3, XNOR_EXP_H_3, XNOR_EXP_L_3, XNOR_EXP_Y_3, "RECOVER   ");

        // Extra trailing cycles so final waveform values are clearly visible
        repeat (16) @(posedge aclk);

        $display("======================================================================");
        if (err_cnt == 8'd0 && pass_cnt == 8'd13)
            $display("  ALL IP AXI4-LITE TESTS PASSED (%0d/13 checks, 0 errors)!", pass_cnt);
        else
            $display("  IP AXI4-LITE TESTS FAILED (pass=%0d, err=%0d)!", pass_cnt, err_cnt);
        $display("======================================================================");
        $finish;
    end

endmodule
