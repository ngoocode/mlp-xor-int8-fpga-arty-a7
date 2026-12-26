`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Module : mlp_xor_core
// Desc   : Pipelined INT8 Fixed-Point MLP 2-4-1 Inference Core (100+ MHz)
//          - Layer 1 (2 -> 4): 2-stage pipelined MAC + ReLU + Shift + Saturate
//            acc1 = W1[j][0]*x0 + W1[j][1]*x1 + (B1[j] <<< shift_l1)
//            h[j] = sat_0_127( ReLU(acc1) >> shift_l1 )
//          - Layer 2 (4 -> 1): Resource-shared pipelined MAC + bias + threshold
//            acc2 = sum_{j=0..3}(W2[j]*h[j]) + (B2 <<< shift_l2)
//            y_logit = sat_int16(acc2 >>> shift_l2)
//            y_pred  = (acc2 >= 0) ? 1'b1 : 1'b0
//          Total core latency: 11 clock cycles (110 ns @ 100 MHz).
////////////////////////////////////////////////////////////////////////////////

module mlp_xor_core (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               soft_rst,
    input  wire               start,

    input  wire [3:0]         shift_l1,
    input  wire [3:0]         shift_l2,

    input  wire signed [7:0]  x0,
    input  wire signed [7:0]  x1,

    // Layer 1 weights (4x2) and biases (4)
    input  wire signed [7:0]  w1_00, w1_01,
    input  wire signed [7:0]  w1_10, w1_11,
    input  wire signed [7:0]  w1_20, w1_21,
    input  wire signed [7:0]  w1_30, w1_31,
    input  wire signed [7:0]  b1_0, b1_1, b1_2, b1_3,

    // Layer 2 weights (4) and bias (1)
    input  wire signed [7:0]  w2_0, w2_1, w2_2, w2_3,
    input  wire signed [7:0]  b2,

    // Outputs
    output reg                busy,
    output reg                done,
    output reg                y_pred,
    output reg  signed [15:0] y_logit,
    output reg  signed [7:0]  h0,
    output reg  signed [7:0]  h1,
    output reg  signed [7:0]  h2,
    output reg  signed [7:0]  h3,
    output reg  [31:0]        cycle_count
);

    localparam [3:0]
        S_IDLE   = 4'd0,
        S_L1_M0  = 4'd1,
        S_L1_A0  = 4'd2,
        S_L1_A1  = 4'd3,
        S_L1_A2  = 4'd4,
        S_L1_A3  = 4'd5,
        S_L2_M0  = 4'd6,
        S_L2_M1  = 4'd7,
        S_L2_M2  = 4'd8,
        S_L2_M3  = 4'd9,
        S_L2_ACC = 4'd10,
        S_L2_OUT = 4'd11;

    reg [3:0]         state;
    reg signed [7:0]  x0_r, x1_r;
    reg signed [15:0] p0_r, p1_r;
    reg signed [23:0] bias_r;
    reg signed [23:0] acc2_reg;
    reg [31:0]        cyc_cnt;

    // -------------------------------------------------------------------------
    // Shared 2x 8-bit signed multiplier mux (Stage 1 - short combinational path)
    // -------------------------------------------------------------------------
    reg signed [7:0] mul0_a, mul0_b;
    reg signed [7:0] mul1_a, mul1_b;
    reg signed [7:0] b1_sel;

    always @(*) begin
        mul0_a = 8'sd0; mul0_b = 8'sd0;
        mul1_a = 8'sd0; mul1_b = 8'sd0;
        b1_sel = 8'sd0;
        case (state)
            S_L1_M0: begin
                mul0_a = w1_00; mul0_b = x0_r;
                mul1_a = w1_01; mul1_b = x1_r;
                b1_sel = b1_0;
            end
            S_L1_A0: begin
                mul0_a = w1_10; mul0_b = x0_r;
                mul1_a = w1_11; mul1_b = x1_r;
                b1_sel = b1_1;
            end
            S_L1_A1: begin
                mul0_a = w1_20; mul0_b = x0_r;
                mul1_a = w1_21; mul1_b = x1_r;
                b1_sel = b1_2;
            end
            S_L1_A2: begin
                mul0_a = w1_30; mul0_b = x0_r;
                mul1_a = w1_31; mul1_b = x1_r;
                b1_sel = b1_3;
            end
            S_L2_M0: begin mul0_a = w2_0; mul0_b = h0; end
            S_L2_M1: begin mul0_a = w2_1; mul0_b = h1; end
            S_L2_M2: begin mul0_a = w2_2; mul0_b = h2; end
            S_L2_M3: begin mul0_a = w2_3; mul0_b = h3; end
            default: ;
        endcase
    end

    wire signed [15:0] prod0_w = mul0_a * mul0_b;
    wire signed [15:0] prod1_w = mul1_a * mul1_b;
    wire signed [23:0] b1_ext  = {{16{b1_sel[7]}}, b1_sel};
    wire signed [23:0] b1_shf  = b1_ext <<< shift_l1;
    wire signed [23:0] b2_ext  = {{16{b2[7]}}, b2};
    wire signed [23:0] b2_shf  = b2_ext <<< shift_l2;

    // -------------------------------------------------------------------------
    // Stage 2: Layer 1 Add + ReLU + Right Shift + Saturate [0, 127]
    // All inputs (p0_r, p1_r, bias_r) are registered -> fast timing closure!
    // -------------------------------------------------------------------------
    wire signed [23:0] l1_acc  = {{8{p0_r[15]}}, p0_r}
                               + {{8{p1_r[15]}}, p1_r}
                               + bias_r;
    wire [23:0]        l1_relu = l1_acc[23] ? 24'd0 : l1_acc[23:0];
    wire [23:0]        l1_shf  = l1_relu >> shift_l1;
    wire signed [7:0]  l1_out  = (l1_shf > 24'd127) ? 8'sd127 : {1'b0, l1_shf[6:0]};

    // -------------------------------------------------------------------------
    // Output arithmetic shift + signed 16-bit saturation (from registered acc2_reg)
    // -------------------------------------------------------------------------
    wire signed [23:0] l2_shifted = acc2_reg >>> shift_l2;
    reg  signed [15:0] l2_logit_sat;

    always @(*) begin
        if (l2_shifted > 24'sd32767)
            l2_logit_sat = 16'sd32767;
        else if (l2_shifted < -24'sd32768)
            l2_logit_sat = -16'sd32768;
        else
            l2_logit_sat = l2_shifted[15:0];
    end

    // -------------------------------------------------------------------------
    // Pipelined Control FSM
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n || soft_rst) begin
            state       <= S_IDLE;
            busy        <= 1'b0;
            done        <= 1'b0;
            x0_r        <= 8'sd0;
            x1_r        <= 8'sd0;
            p0_r        <= 16'sd0;
            p1_r        <= 16'sd0;
            bias_r      <= 24'sd0;
            h0          <= 8'sd0;
            h1          <= 8'sd0;
            h2          <= 8'sd0;
            h3          <= 8'sd0;
            acc2_reg    <= 24'sd0;
            y_pred      <= 1'b0;
            y_logit     <= 16'sd0;
            cyc_cnt     <= 32'd0;
            cycle_count <= 32'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    busy <= 1'b0;
                    if (start) begin
                        x0_r    <= x0;
                        x1_r    <= x1;
                        busy    <= 1'b1;
                        done    <= 1'b0;
                        cyc_cnt <= 32'd1;
                        state   <= S_L1_M0;
                    end
                end

                // Stage 1 for hidden neuron 0
                S_L1_M0: begin
                    p0_r    <= prod0_w;
                    p1_r    <= prod1_w;
                    bias_r  <= b1_shf;
                    cyc_cnt <= cyc_cnt + 32'd1;
                    state   <= S_L1_A0;
                end

                // Stage 2 for neuron 0 | Stage 1 for neuron 1
                S_L1_A0: begin
                    h0      <= l1_out;
                    p0_r    <= prod0_w;
                    p1_r    <= prod1_w;
                    bias_r  <= b1_shf;
                    cyc_cnt <= cyc_cnt + 32'd1;
                    state   <= S_L1_A1;
                end

                // Stage 2 for neuron 1 | Stage 1 for neuron 2
                S_L1_A1: begin
                    h1      <= l1_out;
                    p0_r    <= prod0_w;
                    p1_r    <= prod1_w;
                    bias_r  <= b1_shf;
                    cyc_cnt <= cyc_cnt + 32'd1;
                    state   <= S_L1_A2;
                end

                // Stage 2 for neuron 2 | Stage 1 for neuron 3
                S_L1_A2: begin
                    h2      <= l1_out;
                    p0_r    <= prod0_w;
                    p1_r    <= prod1_w;
                    bias_r  <= b1_shf;
                    cyc_cnt <= cyc_cnt + 32'd1;
                    state   <= S_L1_A3;
                end

                // Stage 2 for neuron 3
                S_L1_A3: begin
                    h3      <= l1_out;
                    cyc_cnt <= cyc_cnt + 32'd1;
                    state   <= S_L2_M0;
                end

                // Layer 2 sequential pipelined MAC (4 hidden neurons)
                S_L2_M0: begin
                    p0_r     <= prod0_w;
                    acc2_reg <= b2_shf;
                    cyc_cnt  <= cyc_cnt + 32'd1;
                    state    <= S_L2_M1;
                end

                S_L2_M1: begin
                    p0_r     <= prod0_w;
                    acc2_reg <= acc2_reg + {{8{p0_r[15]}}, p0_r};
                    cyc_cnt  <= cyc_cnt + 32'd1;
                    state    <= S_L2_M2;
                end

                S_L2_M2: begin
                    p0_r     <= prod0_w;
                    acc2_reg <= acc2_reg + {{8{p0_r[15]}}, p0_r};
                    cyc_cnt  <= cyc_cnt + 32'd1;
                    state    <= S_L2_M3;
                end

                S_L2_M3: begin
                    p0_r     <= prod0_w;
                    acc2_reg <= acc2_reg + {{8{p0_r[15]}}, p0_r};
                    cyc_cnt  <= cyc_cnt + 32'd1;
                    state    <= S_L2_ACC;
                end

                S_L2_ACC: begin
                    acc2_reg <= acc2_reg + {{8{p0_r[15]}}, p0_r};
                    cyc_cnt  <= cyc_cnt + 32'd1;
                    state    <= S_L2_OUT;
                end

                S_L2_OUT: begin
                    y_pred      <= ~acc2_reg[23];
                    y_logit     <= l2_logit_sat;
                    cycle_count <= cyc_cnt;
                    busy        <= 1'b0;
                    done        <= 1'b1;
                    state       <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                    busy  <= 1'b0;
                end
            endcase
        end
    end

endmodule
