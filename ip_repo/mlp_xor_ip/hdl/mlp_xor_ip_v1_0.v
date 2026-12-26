`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Module : mlp_xor_ip_v1_0
// Desc   : AXI4-Lite Slave Wrapper for mlp_xor_core (MLP 2-4-1 INT8 Accelerator)
//
// Register Map (32-bit aligned, 6-bit byte address):
//   0x00 REG_CTRL   (R/W): [0]=START (self-clearing), [1]=SOFT_RST (self-clearing)
//   0x04 REG_STATUS (RO) : [0]=DONE, [1]=BUSY, [31:16]=IP_ID (16'h4D58 = "MX")
//   0x08 REG_CONFIG (R/W): [3:0]=SHIFT_L1 (default 5), [7:4]=SHIFT_L2 (default 5)
//   0x0C REG_INPUT  (R/W): [7:0]=x0 (int8), [15:8]=x1 (int8)
//   0x10 REG_W1_01  (R/W): [7:0]=W1[0][0], [15:8]=W1[0][1], [23:16]=W1[1][0], [31:24]=W1[1][1]
//   0x14 REG_W1_23  (R/W): [7:0]=W1[2][0], [15:8]=W1[2][1], [23:16]=W1[3][0], [31:24]=W1[3][1]
//   0x18 REG_B1     (R/W): [7:0]=B1[0], [15:8]=B1[1], [23:16]=B1[2], [31:24]=B1[3]
//   0x1C REG_W2     (R/W): [7:0]=W2[0], [15:8]=W2[1], [23:16]=W2[2], [31:24]=W2[3]
//   0x20 REG_B2     (R/W): [7:0]=B2
//   0x24 REG_OUTPUT (RO) : [0]=y_pred, [31:16]=y_logit (signed int16)
//   0x28 REG_HIDDEN (RO) : [7:0]=h0, [15:8]=h1, [23:16]=h2, [31:24]=h3
//   0x2C REG_CYCLES (RO) : [31:0]=core inference latency in clock cycles
////////////////////////////////////////////////////////////////////////////////

module mlp_xor_ip_v1_0 #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 6
) (
    input  wire                              s_axi_aclk,
    input  wire                              s_axi_aresetn,

    // Write Address Channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_awaddr,
    input  wire [2:0]                        s_axi_awprot,
    input  wire                              s_axi_awvalid,
    output wire                              s_axi_awready,

    // Write Data Channel
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     s_axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input  wire                              s_axi_wvalid,
    output wire                              s_axi_wready,

    // Write Response Channel
    output wire [1:0]                        s_axi_bresp,
    output wire                              s_axi_bvalid,
    input  wire                              s_axi_bready,

    // Read Address Channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_araddr,
    input  wire [2:0]                        s_axi_arprot,
    input  wire                              s_axi_arvalid,
    output wire                              s_axi_arready,

    // Read Data Channel
    output wire [C_S_AXI_DATA_WIDTH-1:0]     s_axi_rdata,
    output wire [1:0]                        s_axi_rresp,
    output wire                              s_axi_rvalid,
    input  wire                              s_axi_rready
);

    localparam [15:0] IP_ID = 16'h4D58; // "MX" (MLP XOR)

    // AXI4-Lite internal signals
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr;
    reg                          axi_awready;
    reg                          axi_wready;
    reg [1:0]                    axi_bresp;
    reg                          axi_bvalid;
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_araddr;
    reg                          axi_arready;
    reg [C_S_AXI_DATA_WIDTH-1:0] axi_rdata;
    reg [1:0]                    axi_rresp;
    reg                          axi_rvalid;
    reg                          aw_en;

    assign s_axi_awready = axi_awready;
    assign s_axi_wready  = axi_wready;
    assign s_axi_bresp   = axi_bresp;
    assign s_axi_bvalid  = axi_bvalid;
    assign s_axi_arready = axi_arready;
    assign s_axi_rdata   = axi_rdata;
    assign s_axi_rresp   = axi_rresp;
    assign s_axi_rvalid  = axi_rvalid;

    // Software-accessible registers
    reg [31:0] reg_config;
    reg [31:0] reg_input;
    reg [31:0] reg_w1_01;
    reg [31:0] reg_w1_23;
    reg [31:0] reg_b1;
    reg [31:0] reg_w2;
    reg [31:0] reg_b2;

    reg        core_start;
    reg        core_soft_rst;

    // Core status & output wires
    wire               core_busy;
    wire               core_done;
    wire               core_y_pred;
    wire signed [15:0] core_y_logit;
    wire signed [7:0]  core_h0, core_h1, core_h2, core_h3;
    wire [31:0]        core_cycles;

    // -------------------------------------------------------------------------
    // AXI4-Lite Write Handshake
    // -------------------------------------------------------------------------
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            axi_awready <= 1'b0;
            aw_en       <= 1'b1;
        end else begin
            if (~axi_awready && s_axi_awvalid && s_axi_wvalid && aw_en) begin
                axi_awready <= 1'b1;
                aw_en       <= 1'b0;
            end else if (s_axi_bready && axi_bvalid) begin
                aw_en       <= 1'b1;
                axi_awready <= 1'b0;
            end else begin
                axi_awready <= 1'b0;
            end
        end
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            axi_awaddr <= {C_S_AXI_ADDR_WIDTH{1'b0}};
        end else if (~axi_awready && s_axi_awvalid && s_axi_wvalid && aw_en) begin
            axi_awaddr <= s_axi_awaddr;
        end
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            axi_wready <= 1'b0;
        end else begin
            if (~axi_wready && s_axi_wvalid && s_axi_awvalid && aw_en)
                axi_wready <= 1'b1;
            else
                axi_wready <= 1'b0;
        end
    end

    wire slv_reg_wren = axi_wready && s_axi_wvalid && axi_awready && s_axi_awvalid;

    integer byte_idx;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            reg_config    <= 32'h0000_0055; // default shift_l1=5, shift_l2=5 (Q2.5)
            reg_input     <= 32'd0;
            reg_w1_01     <= 32'd0;
            reg_w1_23     <= 32'd0;
            reg_b1        <= 32'd0;
            reg_w2        <= 32'd0;
            reg_b2        <= 32'd0;
            core_start    <= 1'b0;
            core_soft_rst <= 1'b0;
        end else begin
            core_start    <= 1'b0;
            core_soft_rst <= 1'b0;

            if (slv_reg_wren) begin
                case (axi_awaddr[5:2])
                    4'h0: begin // REG_CTRL
                        if (s_axi_wstrb[0]) begin
                            if (s_axi_wdata[0] && !core_busy)
                                core_start <= 1'b1;
                            if (s_axi_wdata[1])
                                core_soft_rst <= 1'b1;
                        end
                    end
                    4'h2: begin // REG_CONFIG
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_config[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    4'h3: begin // REG_INPUT
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_input[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    4'h4: begin // REG_W1_01
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_w1_01[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    4'h5: begin // REG_W1_23
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_w1_23[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    4'h6: begin // REG_B1
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_b1[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    4'h7: begin // REG_W2
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_w2[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    4'h8: begin // REG_B2
                        for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1)
                            if (s_axi_wstrb[byte_idx])
                                reg_b2[(byte_idx*8) +: 8] <= s_axi_wdata[(byte_idx*8) +: 8];
                    end
                    default: ;
                endcase
            end
        end
    end

    // Write Response
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            axi_bvalid <= 1'b0;
            axi_bresp  <= 2'b00;
        end else begin
            if (axi_awready && s_axi_awvalid && ~axi_bvalid && axi_wready && s_axi_wvalid) begin
                axi_bvalid <= 1'b1;
                axi_bresp  <= 2'b00; // OKAY
            end else if (s_axi_bready && axi_bvalid) begin
                axi_bvalid <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // AXI4-Lite Read Handshake
    // -------------------------------------------------------------------------
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            axi_arready <= 1'b0;
            axi_araddr  <= {C_S_AXI_ADDR_WIDTH{1'b0}};
        end else begin
            if (~axi_arready && s_axi_arvalid) begin
                axi_arready <= 1'b1;
                axi_araddr  <= s_axi_araddr;
            end else begin
                axi_arready <= 1'b0;
            end
        end
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            axi_rvalid <= 1'b0;
            axi_rresp  <= 2'b00;
        end else begin
            if (axi_arready && s_axi_arvalid && ~axi_rvalid) begin
                axi_rvalid <= 1'b1;
                axi_rresp  <= 2'b00; // OKAY
            end else if (axi_rvalid && s_axi_rready) begin
                axi_rvalid <= 1'b0;
            end
        end
    end

    wire slv_reg_rden = axi_arready & s_axi_arvalid & ~axi_rvalid;
    reg [31:0] reg_data_out;

    always @(*) begin
        case (axi_araddr[5:2])
            4'h0: reg_data_out = 32'd0;
            4'h1: reg_data_out = {IP_ID, 14'd0, core_busy, core_done};
            4'h2: reg_data_out = reg_config;
            4'h3: reg_data_out = reg_input;
            4'h4: reg_data_out = reg_w1_01;
            4'h5: reg_data_out = reg_w1_23;
            4'h6: reg_data_out = reg_b1;
            4'h7: reg_data_out = reg_w2;
            4'h8: reg_data_out = reg_b2;
            4'h9: reg_data_out = {core_y_logit, 15'd0, core_y_pred};
            4'hA: reg_data_out = {core_h3, core_h2, core_h1, core_h0};
            4'hB: reg_data_out = core_cycles;
            default: reg_data_out = 32'd0;
        endcase
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn)
            axi_rdata <= 32'd0;
        else if (slv_reg_rden)
            axi_rdata <= reg_data_out;
    end

    // -------------------------------------------------------------------------
    // MLP 2-4-1 INT8 Inference Core Instance
    // -------------------------------------------------------------------------
    mlp_xor_core u_core (
        .clk         (s_axi_aclk),
        .rst_n       (s_axi_aresetn),
        .soft_rst    (core_soft_rst),
        .start       (core_start),
        .shift_l1    (reg_config[3:0]),
        .shift_l2    (reg_config[7:4]),
        .x0          (reg_input[7:0]),
        .x1          (reg_input[15:8]),
        .w1_00       (reg_w1_01[7:0]),
        .w1_01       (reg_w1_01[15:8]),
        .w1_10       (reg_w1_01[23:16]),
        .w1_11       (reg_w1_01[31:24]),
        .w1_20       (reg_w1_23[7:0]),
        .w1_21       (reg_w1_23[15:8]),
        .w1_30       (reg_w1_23[23:16]),
        .w1_31       (reg_w1_23[31:24]),
        .b1_0        (reg_b1[7:0]),
        .b1_1        (reg_b1[15:8]),
        .b1_2        (reg_b1[23:16]),
        .b1_3        (reg_b1[31:24]),
        .w2_0        (reg_w2[7:0]),
        .w2_1        (reg_w2[15:8]),
        .w2_2        (reg_w2[23:16]),
        .w2_3        (reg_w2[31:24]),
        .b2          (reg_b2[7:0]),
        .busy        (core_busy),
        .done        (core_done),
        .y_pred      (core_y_pred),
        .y_logit     (core_y_logit),
        .h0          (core_h0),
        .h1          (core_h1),
        .h2          (core_h2),
        .h3          (core_h3),
        .cycle_count (core_cycles)
    );

endmodule
