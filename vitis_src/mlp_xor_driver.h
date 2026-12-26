#ifndef MLP_XOR_DRIVER_H
#define MLP_XOR_DRIVER_H

#include <stdint.h>
#include "mlp_weights.h"

/* Register offsets matching mlp_xor_ip_v1_0.v */
#define MLP_REG_CTRL    0x00U
#define MLP_REG_STATUS  0x04U
#define MLP_REG_CONFIG  0x08U
#define MLP_REG_INPUT   0x0CU
#define MLP_REG_W1_01   0x10U
#define MLP_REG_W1_23   0x14U
#define MLP_REG_B1      0x18U
#define MLP_REG_W2      0x1CU
#define MLP_REG_B2      0x20U
#define MLP_REG_OUTPUT  0x24U
#define MLP_REG_HIDDEN  0x28U
#define MLP_REG_CYCLES  0x2CU

#define MLP_CTRL_START      (1U << 0)
#define MLP_CTRL_SOFT_RST   (1U << 1)
#define MLP_STATUS_DONE     (1U << 0)
#define MLP_STATUS_BUSY     (1U << 1)
#define MLP_EXPECTED_ID     0x4D58U /* "MX" */

typedef struct {
    uint8_t  y_pred;
    int16_t  y_logit;
    int8_t   hidden[4];
    uint32_t core_cycles;
} mlp_result_t;

uint16_t mlp_hw_get_id(uint32_t base_addr);
void     mlp_hw_soft_reset(uint32_t base_addr);
int      mlp_hw_load_weights(uint32_t base_addr, const mlp_model_t *model);
void     mlp_hw_read_weights(uint32_t base_addr, mlp_model_t *out_model);
int      mlp_hw_infer(uint32_t base_addr, int8_t x0, int8_t x1, mlp_result_t *res);

/* Bit-exact software reference (runs on MicroBlaze CPU for speedup & accuracy comparison) */
void     mlp_sw_infer(const mlp_model_t *model, int8_t x0, int8_t x1, mlp_result_t *res);

#endif /* MLP_XOR_DRIVER_H */
