#include "mlp_xor_driver.h"
#include "xil_io.h"

static inline uint32_t pack4(int8_t b0, int8_t b1, int8_t b2, int8_t b3) {
    return ((uint32_t)(uint8_t)b0)
         | ((uint32_t)(uint8_t)b1 << 8)
         | ((uint32_t)(uint8_t)b2 << 16)
         | ((uint32_t)(uint8_t)b3 << 24);
}

static inline int32_t arith_rshift32(int32_t val, uint8_t shift) {
    if (shift == 0) return val;
    if (val >= 0) return val >> shift;
    /* Floor toward -infinity to match Verilog >>> and Python >> bit-exact */
    return -(((-val) + ((1 << shift) - 1)) >> shift);
}

uint16_t mlp_hw_get_id(uint32_t base_addr) {
    uint32_t st = Xil_In32(base_addr + MLP_REG_STATUS);
    return (uint16_t)((st >> 16) & 0xFFFFU);
}

void mlp_hw_soft_reset(uint32_t base_addr) {
    Xil_Out32(base_addr + MLP_REG_CTRL, MLP_CTRL_SOFT_RST);
}

int mlp_hw_load_weights(uint32_t base_addr, const mlp_model_t *m) {
    uint32_t cfg   = ((uint32_t)(m->shift_l2 & 0x0FU) << 4) | ((uint32_t)(m->shift_l1 & 0x0FU));
    uint32_t w1_01 = pack4(m->w1[0][0], m->w1[0][1], m->w1[1][0], m->w1[1][1]);
    uint32_t w1_23 = pack4(m->w1[2][0], m->w1[2][1], m->w1[3][0], m->w1[3][1]);
    uint32_t b1    = pack4(m->b1[0], m->b1[1], m->b1[2], m->b1[3]);
    uint32_t w2    = pack4(m->w2[0], m->w2[1], m->w2[2], m->w2[3]);
    uint32_t b2    = (uint32_t)(uint8_t)m->b2;

    Xil_Out32(base_addr + MLP_REG_CONFIG, cfg);
    Xil_Out32(base_addr + MLP_REG_W1_01,  w1_01);
    Xil_Out32(base_addr + MLP_REG_W1_23,  w1_23);
    Xil_Out32(base_addr + MLP_REG_B1,     b1);
    Xil_Out32(base_addr + MLP_REG_W2,     w2);
    Xil_Out32(base_addr + MLP_REG_B2,     b2);

    /* Read-back verification */
    if (Xil_In32(base_addr + MLP_REG_CONFIG) != cfg)   return -1;
    if (Xil_In32(base_addr + MLP_REG_W1_01)  != w1_01) return -2;
    if (Xil_In32(base_addr + MLP_REG_W1_23)  != w1_23) return -3;
    if (Xil_In32(base_addr + MLP_REG_B1)     != b1)    return -4;
    if (Xil_In32(base_addr + MLP_REG_W2)     != w2)    return -5;
    if ((Xil_In32(base_addr + MLP_REG_B2) & 0xFFU) != b2) return -6;

    return 0;
}

void mlp_hw_read_weights(uint32_t base_addr, mlp_model_t *m) {
    uint32_t cfg   = Xil_In32(base_addr + MLP_REG_CONFIG);
    uint32_t w1_01 = Xil_In32(base_addr + MLP_REG_W1_01);
    uint32_t w1_23 = Xil_In32(base_addr + MLP_REG_W1_23);
    uint32_t b1    = Xil_In32(base_addr + MLP_REG_B1);
    uint32_t w2    = Xil_In32(base_addr + MLP_REG_W2);
    uint32_t b2    = Xil_In32(base_addr + MLP_REG_B2);

    m->shift_l1 = (uint8_t)(cfg & 0x0FU);
    m->shift_l2 = (uint8_t)((cfg >> 4) & 0x0FU);

    m->w1[0][0] = (int8_t)(w1_01 & 0xFFU);
    m->w1[0][1] = (int8_t)((w1_01 >> 8) & 0xFFU);
    m->w1[1][0] = (int8_t)((w1_01 >> 16) & 0xFFU);
    m->w1[1][1] = (int8_t)((w1_01 >> 24) & 0xFFU);

    m->w1[2][0] = (int8_t)(w1_23 & 0xFFU);
    m->w1[2][1] = (int8_t)((w1_23 >> 8) & 0xFFU);
    m->w1[3][0] = (int8_t)((w1_23 >> 16) & 0xFFU);
    m->w1[3][1] = (int8_t)((w1_23 >> 24) & 0xFFU);

    m->b1[0] = (int8_t)(b1 & 0xFFU);
    m->b1[1] = (int8_t)((b1 >> 8) & 0xFFU);
    m->b1[2] = (int8_t)((b1 >> 16) & 0xFFU);
    m->b1[3] = (int8_t)((b1 >> 24) & 0xFFU);

    m->w2[0] = (int8_t)(w2 & 0xFFU);
    m->w2[1] = (int8_t)((w2 >> 8) & 0xFFU);
    m->w2[2] = (int8_t)((w2 >> 16) & 0xFFU);
    m->w2[3] = (int8_t)((w2 >> 24) & 0xFFU);

    m->b2    = (int8_t)(b2 & 0xFFU);
}

int mlp_hw_infer(uint32_t base_addr, int8_t x0, int8_t x1, mlp_result_t *res) {
    uint32_t inp = pack4(x0, x1, 0, 0);
    Xil_Out32(base_addr + MLP_REG_INPUT, inp);
    Xil_Out32(base_addr + MLP_REG_CTRL, MLP_CTRL_START);

    uint32_t timeout = 100000U;
    while ((Xil_In32(base_addr + MLP_REG_STATUS) & MLP_STATUS_DONE) == 0U) {
        if (--timeout == 0U) {
            return -1; /* Hardware timeout */
        }
    }

    uint32_t out_reg = Xil_In32(base_addr + MLP_REG_OUTPUT);
    uint32_t hid_reg = Xil_In32(base_addr + MLP_REG_HIDDEN);
    uint32_t cyc_reg = Xil_In32(base_addr + MLP_REG_CYCLES);

    res->y_pred      = (uint8_t)(out_reg & 0x1U);
    res->y_logit     = (int16_t)((out_reg >> 16) & 0xFFFFU);
    res->hidden[0]   = (int8_t)(hid_reg & 0xFFU);
    res->hidden[1]   = (int8_t)((hid_reg >> 8) & 0xFFU);
    res->hidden[2]   = (int8_t)((hid_reg >> 16) & 0xFFU);
    res->hidden[3]   = (int8_t)((hid_reg >> 24) & 0xFFU);
    res->core_cycles = cyc_reg;

    return 0;
}

void mlp_sw_infer(const mlp_model_t *m, int8_t x0, int8_t x1, mlp_result_t *res) {
    int32_t acc2 = 0;

    for (int j = 0; j < 4; j++) {
        int32_t acc1 = ((int32_t)m->w1[j][0] * (int32_t)x0)
                     + ((int32_t)m->w1[j][1] * (int32_t)x1)
                     + ((int32_t)m->b1[j] << m->shift_l1);
        int32_t h_val = 0;
        if (acc1 > 0) {
            h_val = acc1 >> m->shift_l1;
            if (h_val > 127) h_val = 127;
        }
        res->hidden[j] = (int8_t)h_val;
        acc2 += (int32_t)m->w2[j] * h_val;
    }

    acc2 += ((int32_t)m->b2 << m->shift_l2);
    int32_t shifted = arith_rshift32(acc2, m->shift_l2);
    if (shifted > 32767) shifted = 32767;
    if (shifted < -32768) shifted = -32768;

    res->y_logit     = (int16_t)shifted;
    res->y_pred      = (acc2 >= 0) ? 1U : 0U;
    res->core_cycles = 0;
}
