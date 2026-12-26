/*
 * Arty A7-35T MicroBlaze Firmware for mlp_xor_ip (MLP 2-4-1 INT8 Accelerator)
 * Features:
 *   - Type A: Load preset XOR & XNOR INT8 weights from C arrays (with readback verify)
 *   - Type B: Upload custom INT8 weights live over UART (115200 8N1) from Python PC
 *   - Hardware vs Software (MicroBlaze CPU) bit-exact verification & cycle benchmark
 *   - Interactive Switch (SW0, SW1, SW2) & LED (LD0..LD3) real-time demo on Arty A7-35T
 */

#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "xparameters.h"
#include "xil_printf.h"
#include "xil_io.h"
#include "xuartlite_l.h"
#include "xgpio.h"
#include "xtmrctr.h"
#include "sleep.h"

#include "mlp_weights.h"
#include "mlp_xor_driver.h"

#define MLP_BASEADDR   XPAR_MLP_XOR_IP_0_BASEADDR
#define UART_BASEADDR  XPAR_AXI_UARTLITE_0_BASEADDR
#define GPIO_DEV_ID    XPAR_AXI_GPIO_0_DEVICE_ID
#define TMR_DEV_ID     XPAR_AXI_TIMER_0_DEVICE_ID

#define GPIO_CH_SW     1U  /* dip_switches_4bits */
#define GPIO_CH_LED    2U  /* led_4bits          */

static XGpio   g_gpio;
static XTmrCtr g_timer;
static mlp_model_t g_active_model;
static int g_is_custom_model = 0;

static void print_banner(void) {
    xil_printf("\r\n===================================================================\r\n");
    xil_printf("  Arty A7-35T | MicroBlaze + mlp_xor_ip (MLP 2-4-1 INT8 Q2.5)\r\n");
    xil_printf("===================================================================\r\n");
}

static void print_menu(void) {
    xil_printf("\r\n--- UART MENU (115200 8N1) & BOARD SWITCHES ---\r\n");
    xil_printf("  [1] Load XOR weights  (Type A) + Self-Test + Benchmark\r\n");
    xil_printf("  [2] Load XNOR weights (Type A) + Self-Test + Benchmark\r\n");
    xil_printf("  [t] Run 4-case test with currently loaded IP weights\r\n");
    xil_printf("  [w] Upload new INT8 weights over UART from Python (Type B)\r\n");
    xil_printf("  [d] Dump current weights directly from IP AXI4-Lite registers\r\n");
    xil_printf("  [h] Show this menu\r\n");
    xil_printf("  Board Demo: SW0=x0, SW1=x1, SW2=model(0:XOR,1:XNOR)\r\n");
    xil_printf("              LD0=y_pred, LD1=x0, LD2=x1, LD3=model_indicator\r\n");
    xil_printf("-------------------------------------------------------------------\r\n");
}

static void dump_ip_registers(void) {
    mlp_model_t r;
    mlp_hw_read_weights(MLP_BASEADDR, &r);
    xil_printf("\r\n[REG DUMP] shift_l1=%d, shift_l2=%d\r\n", r.shift_l1, r.shift_l2);
    xil_printf("  W1 = [[%d,%d], [%d,%d], [%d,%d], [%d,%d]]\r\n",
               r.w1[0][0], r.w1[0][1], r.w1[1][0], r.w1[1][1],
               r.w1[2][0], r.w1[2][1], r.w1[3][0], r.w1[3][1]);
    xil_printf("  B1 = [%d, %d, %d, %d]\r\n", r.b1[0], r.b1[1], r.b1[2], r.b1[3]);
    xil_printf("  W2 = [%d, %d, %d, %d],  B2 = %d\r\n",
               r.w2[0], r.w2[1], r.w2[2], r.w2[3], r.b2);
}

static void run_4case_test(const mlp_model_t *ref_model, int check_golden) {
    const uint8_t in_bits[4][2] = {{0, 0}, {0, 1}, {1, 0}, {1, 1}};
    int pass_cnt = 0;
    uint32_t total_hw_axi_cyc = 0;
    uint32_t total_sw_cyc = 0;
    uint32_t core_cyc = 0;

    xil_printf("\r\n[TEST] Model: %s (shift_l1=%d, shift_l2=%d)\r\n",
               ref_model->name ? ref_model->name : "CUSTOM_UART",
               ref_model->shift_l1, ref_model->shift_l2);
    xil_printf("  In    | HW Hidden         | HW Logit | HW y | SW Logit | SW y | Status\r\n");
    xil_printf("  ------+-------------------+----------+------+----------+------+-------\r\n");

    for (int i = 0; i < 4; i++) {
        int8_t x0 = in_bits[i][0] ? MLP_INPUT_HIGH : MLP_INPUT_LOW;
        int8_t x1 = in_bits[i][1] ? MLP_INPUT_HIGH : MLP_INPUT_LOW;
        mlp_result_t hw_res, sw_res;

        /* Measure HW inference (including AXI4-Lite call overhead) */
        XTmrCtr_Reset(&g_timer, 0);
        XTmrCtr_Start(&g_timer, 0);
        int rc = mlp_hw_infer(MLP_BASEADDR, x0, x1, &hw_res);
        uint32_t t_hw = XTmrCtr_GetValue(&g_timer, 0);
        XTmrCtr_Stop(&g_timer, 0);

        /* Measure SW inference on MicroBlaze CPU */
        XTmrCtr_Reset(&g_timer, 0);
        XTmrCtr_Start(&g_timer, 0);
        mlp_sw_infer(ref_model, x0, x1, &sw_res);
        uint32_t t_sw = XTmrCtr_GetValue(&g_timer, 0);
        XTmrCtr_Stop(&g_timer, 0);

        total_hw_axi_cyc += t_hw;
        total_sw_cyc     += t_sw;
        core_cyc          = hw_res.core_cycles;

        int match_sw = (rc == 0)
                    && (hw_res.y_pred == sw_res.y_pred)
                    && (hw_res.y_logit == sw_res.y_logit)
                    && (hw_res.hidden[0] == sw_res.hidden[0])
                    && (hw_res.hidden[1] == sw_res.hidden[1])
                    && (hw_res.hidden[2] == sw_res.hidden[2])
                    && (hw_res.hidden[3] == sw_res.hidden[3]);

        int match_gold = 1;
        if (check_golden) {
            match_gold = (hw_res.y_pred == ref_model->expected_pred[i])
                      && (hw_res.y_logit == ref_model->expected_logit[i])
                      && (hw_res.hidden[0] == ref_model->expected_hidden[i][0])
                      && (hw_res.hidden[1] == ref_model->expected_hidden[i][1])
                      && (hw_res.hidden[2] == ref_model->expected_hidden[i][2])
                      && (hw_res.hidden[3] == ref_model->expected_hidden[i][3]);
        }

        if (match_sw && match_gold) pass_cnt++;

        xil_printf("  (%d,%d) | [%3d,%3d,%3d,%3d] | %8d |  %d   | %8d |  %d   | %s\r\n",
                   in_bits[i][0], in_bits[i][1],
                   (int)hw_res.hidden[0], (int)hw_res.hidden[1],
                   (int)hw_res.hidden[2], (int)hw_res.hidden[3],
                   (int)hw_res.y_logit, (int)hw_res.y_pred,
                   (int)sw_res.y_logit, (int)sw_res.y_pred,
                   (match_sw && match_gold) ? "PASS" : "FAIL");
    }

    xil_printf("  Result: %d/4 PASS (bit-exact HW vs SW%s)\r\n",
               pass_cnt, check_golden ? " vs Python Golden" : "");
    xil_printf("  Timing (avg/inference @ 100 MHz):\r\n");
    xil_printf("    - IP Core Latency  : %lu cycles (%lu ns)\r\n",
               (unsigned long)core_cyc, (unsigned long)(core_cyc * 10U));
    xil_printf("    - HW + AXI Driver  : %lu cycles\r\n", (unsigned long)(total_hw_axi_cyc / 4U));
    xil_printf("    - SW MicroBlaze C  : %lu cycles\r\n", (unsigned long)(total_sw_cyc / 4U));
}

static void load_preset_model(const mlp_model_t *m, int run_test) {
    int rc = mlp_hw_load_weights(MLP_BASEADDR, m);
    if (rc != 0) {
        xil_printf("[ERROR] Failed to load/verify weights for %s (rc=%d)\r\n", m->name, rc);
        return;
    }
    g_active_model = *m;
    g_is_custom_model = 0;
    xil_printf("\r\n[OK] Loaded & verified %s weights into mlp_xor_ip.\r\n", m->name);
    if (run_test) {
        run_4case_test(&g_active_model, 1);
    }
}

/* Parse a line of 19 signed integers sent over UART (Type B) */
static int uart_readline(char *buf, int max_len) {
    int idx = 0;
    while (idx < max_len - 1) {
        u8 ch = XUartLite_RecvByte(UART_BASEADDR);
        if (ch == '\r' || ch == '\n') {
            if (idx == 0) continue; /* skip leading newline */
            break;
        }
        buf[idx++] = (char)ch;
    }
    buf[idx] = '\0';
    return idx;
}

static int parse_19_ints(const char *line, int vals[19]) {
    int count = 0;
    const char *p = line;
    while (*p != '\0' && count < 19) {
        while (*p == ' ' || *p == ',' || *p == '\t') p++;
        if (*p == '\0') break;
        int sign = 1;
        if (*p == '-') { sign = -1; p++; }
        else if (*p == '+') { p++; }
        if (*p < '0' || *p > '9') return -1;
        int v = 0;
        while (*p >= '0' && *p <= '9') {
            v = v * 10 + (*p - '0');
            p++;
        }
        vals[count++] = sign * v;
    }
    return count;
}

static void handle_uart_weight_upload(void) {
    char line[256];
    int v[19];

    xil_printf("\r\nREADY_WEIGHTS\r\n");
    xil_printf("Send 19 ints: shift_l1 shift_l2 w1_00 w1_01 w1_10 w1_11 w1_20 w1_21 w1_30 w1_31 b1_0..3 w2_0..3 b2\r\n");
    uart_readline(line, sizeof(line));

    int n = parse_19_ints(line, v);
    if (n != 19) {
        xil_printf("WEIGHTS_ERR parsed=%d (expected 19)\r\n", n);
        return;
    }

    mlp_model_t custom;
    memset(&custom, 0, sizeof(custom));
    custom.name     = "CUSTOM_UART";
    custom.shift_l1 = (uint8_t)(v[0] & 0x0F);
    custom.shift_l2 = (uint8_t)(v[1] & 0x0F);
    custom.w1[0][0] = (int8_t)v[2];
    custom.w1[0][1] = (int8_t)v[3];
    custom.w1[1][0] = (int8_t)v[4];
    custom.w1[1][1] = (int8_t)v[5];
    custom.w1[2][0] = (int8_t)v[6];
    custom.w1[2][1] = (int8_t)v[7];
    custom.w1[3][0] = (int8_t)v[8];
    custom.w1[3][1] = (int8_t)v[9];
    custom.b1[0]    = (int8_t)v[10];
    custom.b1[1]    = (int8_t)v[11];
    custom.b1[2]    = (int8_t)v[12];
    custom.b1[3]    = (int8_t)v[13];
    custom.w2[0]    = (int8_t)v[14];
    custom.w2[1]    = (int8_t)v[15];
    custom.w2[2]    = (int8_t)v[16];
    custom.w2[3]    = (int8_t)v[17];
    custom.b2       = (int8_t)v[18];

    int rc = mlp_hw_load_weights(MLP_BASEADDR, &custom);
    if (rc != 0) {
        xil_printf("WEIGHTS_ERR hw_verify_rc=%d\r\n", rc);
        return;
    }

    g_active_model = custom;
    g_is_custom_model = 1;
    xil_printf("WEIGHTS_LOADED_OK\r\n");
    dump_ip_registers();
    run_4case_test(&g_active_model, 0);
}

static void update_gpio_demo(uint32_t sw_val, int verbose) {
    uint8_t x0_bit = (uint8_t)((sw_val >> 0) & 0x1U);
    uint8_t x1_bit = (uint8_t)((sw_val >> 1) & 0x1U);
    int8_t  x0_q   = x0_bit ? MLP_INPUT_HIGH : MLP_INPUT_LOW;
    int8_t  x1_q   = x1_bit ? MLP_INPUT_HIGH : MLP_INPUT_LOW;

    mlp_result_t res;
    mlp_hw_infer(MLP_BASEADDR, x0_q, x1_q, &res);

    uint32_t model_led = (g_is_custom_model || (strcmp(g_active_model.name, "XNOR") == 0)) ? 1U : 0U;
    uint32_t leds = ((uint32_t)res.y_pred << 0)
                  | ((uint32_t)x0_bit     << 1)
                  | ((uint32_t)x1_bit     << 2)
                  | (model_led            << 3);
    XGpio_DiscreteWrite(&g_gpio, GPIO_CH_LED, leds);

    if (verbose) {
        xil_printf("[SW DEMO | %s] SW=(%d,%d) -> y_pred=%d (logit=%d, hidden=[%d,%d,%d,%d], cyc=%lu) | LED=0x%X\r\n",
                   g_active_model.name, x0_bit, x1_bit,
                   (int)res.y_pred, (int)res.y_logit,
                   (int)res.hidden[0], (int)res.hidden[1],
                   (int)res.hidden[2], (int)res.hidden[3],
                   (unsigned long)res.core_cycles, (unsigned int)leds);
    }
}

int main(void) {
    print_banner();

    /* Initialize GPIO (Ch1 = Switches input, Ch2 = LEDs output) */
    XGpio_Initialize(&g_gpio, GPIO_DEV_ID);
    XGpio_SetDataDirection(&g_gpio, GPIO_CH_SW,  0xFU);
    XGpio_SetDataDirection(&g_gpio, GPIO_CH_LED, 0x0U);

    /* Initialize AXI Timer */
    XTmrCtr_Initialize(&g_timer, TMR_DEV_ID);
    XTmrCtr_SetOptions(&g_timer, 0, XTC_AUTO_RELOAD_OPTION);

    /* 1. Verify custom IP presence via IP_ID */
    uint16_t id = mlp_hw_get_id(MLP_BASEADDR);
    xil_printf("[INIT] mlp_xor_ip @ 0x%08lX | IP_ID = 0x%04X (%s)\r\n",
               (unsigned long)MLP_BASEADDR, id,
               (id == MLP_EXPECTED_ID) ? "OK: MX" : "MISMATCH!");

    /* 2. Automatic boot demo: XOR -> dynamic reload XNOR -> back to XOR */
    load_preset_model(&MLP_MODEL_XOR, 1);
    load_preset_model(&MLP_MODEL_XNOR, 1);
    load_preset_model(&MLP_MODEL_XOR, 0);

    print_menu();

    uint32_t prev_sw = XGpio_DiscreteRead(&g_gpio, GPIO_CH_SW) & 0x7U;
    uint32_t prev_sw2 = (prev_sw >> 2) & 0x1U;
    update_gpio_demo(prev_sw, 1);

    /* Interactive loop: poll switches (with 25 ms software debounce) + non-blocking UART */
    while (1) {
        uint32_t sw = XGpio_DiscreteRead(&g_gpio, GPIO_CH_SW) & 0x7U;
        if (sw != prev_sw) {
            uint32_t sw_confirm;
            do {
                sw_confirm = sw;
                usleep(25000U);
                sw = XGpio_DiscreteRead(&g_gpio, GPIO_CH_SW) & 0x7U;
            } while (sw != sw_confirm);

            if (sw != prev_sw) {
                uint32_t sw2 = (sw >> 2) & 0x1U;
                if (sw2 != prev_sw2) {
                    load_preset_model(sw2 ? &MLP_MODEL_XNOR : &MLP_MODEL_XOR, 0);
                    prev_sw2 = sw2;
                }
                update_gpio_demo(sw, 1);
                prev_sw = sw;
            }
        }

        if (!XUartLite_IsReceiveEmpty(UART_BASEADDR)) {
            u8 cmd = XUartLite_RecvByte(UART_BASEADDR);
            switch (cmd) {
                case '1':
                    load_preset_model(&MLP_MODEL_XOR, 1);
                    update_gpio_demo(prev_sw, 0);
                    break;
                case '2':
                    load_preset_model(&MLP_MODEL_XNOR, 1);
                    update_gpio_demo(prev_sw, 0);
                    break;
                case 't':
                case 'T':
                    run_4case_test(&g_active_model, !g_is_custom_model);
                    break;
                case 'w':
                case 'W':
                    handle_uart_weight_upload();
                    update_gpio_demo(prev_sw, 1);
                    break;
                case 'd':
                case 'D':
                    dump_ip_registers();
                    break;
                case 'h':
                case 'H':
                    print_menu();
                    break;
                default:
                    break;
            }
        }
    }

    return 0;
}
