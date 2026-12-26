#!/usr/bin/env python3
"""
MLP 2-4-1 Trainer & INT8 Quantizer (Fixed-Point Q2.5) for FPGA Hardware Inference
Target IP : mlp_xor_ip (AXI4-Lite Slave on Arty A7-35T + MicroBlaze)
Tasks     : XOR (primary) + XNOR (secondary demo for dynamic weight reload)

Zero external dependencies (uses Python standard library only).
Generates:
  - generated/mlp_weights.h   (C header for Vitis firmware)
  - generated/tb_vectors.vh   (Verilog include for RTL testbench)
  - generated/weights_xor.json
  - generated/weights_xnor.json
"""

import json
import math
import os
import random

# Fixed-point configuration: Q2.5 (scale = 32 = 2^5, range [-4.0, +3.96875])
SHIFT_L1 = 5
SHIFT_L2 = 5
SCALE = 1 << SHIFT_L1  # 32
INPUT_HIGH = SCALE     # logic '1' -> +32 (+1.0 in Q2.5)
INPUT_LOW = 0          # logic '0' -> 0   ( 0.0 in Q2.5)


def clamp_int8(val: int) -> int:
    return max(-128, min(127, val))


def clamp_relu_int8(val: int) -> int:
    return max(0, min(127, val))


def quantize_int8(val_f: float, scale: int = SCALE) -> int:
    return clamp_int8(int(round(val_f * scale)))


def sigmoid(x: float) -> float:
    if x >= 0:
        z = math.exp(-x)
        return 1.0 / (1.0 + z)
    z = math.exp(x)
    return z / (1.0 + z)


def relu(x: float) -> float:
    return x if x > 0.0 else 0.0


def forward_float(x0: float, x1: float, w1, b1, w2, b2):
    h = []
    for j in range(4):
        z = w1[j][0] * x0 + w1[j][1] * x1 + b1[j]
        h.append(relu(z))
    logit = sum(w2[j] * h[j] for j in range(4)) + b2
    prob = sigmoid(logit)
    return h, logit, prob


def forward_int8_bit_exact(x0_q: int, x1_q: int, w1_q, b1_q, w2_q, b2_q,
                           shift_l1: int = SHIFT_L1, shift_l2: int = SHIFT_L2):
    """
    Bit-exact integer inference matching mlp_xor_core.v (Verilog) and mlp_infer_sw (C).
    All inputs, weights, and biases are signed int8 [-128, 127].
    """
    h_q = []
    for j in range(4):
        acc1 = (w1_q[j][0] * x0_q) + (w1_q[j][1] * x1_q) + (b1_q[j] << shift_l1)
        if acc1 <= 0:
            h_val = 0
        else:
            shifted = acc1 >> shift_l1
            h_val = 127 if shifted > 127 else shifted
        h_q.append(h_val)

    acc2 = (
        w2_q[0] * h_q[0]
        + w2_q[1] * h_q[1]
        + w2_q[2] * h_q[2]
        + w2_q[3] * h_q[3]
        + (b2_q << shift_l2)
    )
    # Arithmetic right shift in Python (floor toward -inf) matches Verilog >>> on signed 24-bit
    y_logit = acc2 >> shift_l2
    y_logit = max(-32768, min(32767, y_logit))
    y_pred = 1 if acc2 >= 0 else 0
    return h_q, y_logit, y_pred, acc2


def train_mlp(dataset, name: str, max_restarts: int = 30):
    """
    Train MLP 2-4-1 with ReLU hidden layer and BCE loss.
    Applies weight box constraint [-3.5, +3.5] during training (quantization-aware range)
    and verifies 100% accuracy + strong decision margin after INT8 quantization.
    """
    for attempt in range(max_restarts):
        rng = random.Random(2026 + attempt * 37 + (0 if name == "XOR" else 1000))
        w1 = [[rng.uniform(-1.5, 1.5), rng.uniform(-1.5, 1.5)] for _ in range(4)]
        b1 = [rng.uniform(-0.8, 0.8) for _ in range(4)]
        w2 = [rng.uniform(-1.5, 1.5) for _ in range(4)]
        b2 = rng.uniform(-0.5, 0.5)

        lr = 0.08
        wd = 1e-4
        w_clip = 3.5  # safely within Q2.5 int8 range [-4.0, +3.96875]

        for _epoch in range(4000):
            dw1 = [[0.0, 0.0] for _ in range(4)]
            db1 = [0.0 for _ in range(4)]
            dw2 = [0.0 for _ in range(4)]
            db2 = 0.0

            for x0, x1, target in dataset:
                h, logit, prob = forward_float(x0, x1, w1, b1, w2, b2)
                d_logit = prob - target  # d(BCE)/d(logit)

                db2 += d_logit
                for j in range(4):
                    dw2[j] += d_logit * h[j]
                    if h[j] > 0.0:
                        d_z = d_logit * w2[j]
                        dw1[j][0] += d_z * x0
                        dw1[j][1] += d_z * x1
                        db1[j] += d_z

            n = float(len(dataset))
            b2 -= lr * (db2 / n + wd * b2)
            b2 = max(-w_clip, min(w_clip, b2))
            for j in range(4):
                w2[j] -= lr * (dw2[j] / n + wd * w2[j])
                w2[j] = max(-w_clip, min(w_clip, w2[j]))
                b1[j] -= lr * (db1[j] / n + wd * b1[j])
                b1[j] = max(-w_clip, min(w_clip, b1[j]))
                for i in range(2):
                    w1[j][i] -= lr * (dw1[j][i] / n + wd * w1[j][i])
                    w1[j][i] = max(-w_clip, min(w_clip, w1[j][i]))

        # Quantize to int8 (Q2.5)
        w1_q = [[quantize_int8(w1[j][0]), quantize_int8(w1[j][1])] for j in range(4)]
        b1_q = [quantize_int8(b1[j]) for j in range(4)]
        w2_q = [quantize_int8(w2[j]) for j in range(4)]
        b2_q = quantize_int8(b2)

        # Verify bit-exact INT8 accuracy & strong margin (|y_logit| >= 40 ~ 1.25 in float)
        ok = True
        min_margin = 999999
        results = []
        for x0, x1, target in dataset:
            x0_q = INPUT_HIGH if x0 > 0.5 else INPUT_LOW
            x1_q = INPUT_HIGH if x1 > 0.5 else INPUT_LOW
            h_f, logit_f, prob_f = forward_float(x0, x1, w1, b1, w2, b2)
            h_q, logit_q, pred_q, acc2 = forward_int8_bit_exact(
                x0_q, x1_q, w1_q, b1_q, w2_q, b2_q
            )
            if pred_q != target:
                ok = False
                break
            min_margin = min(min_margin, abs(logit_q))
            results.append({
                "x0_bit": int(x0),
                "x1_bit": int(x1),
                "x0_q": x0_q,
                "x1_q": x1_q,
                "target": int(target),
                "float_logit": round(logit_f, 4),
                "float_prob": round(prob_f, 4),
                "int8_hidden": h_q,
                "int8_logit": logit_q,
                "int8_pred": pred_q,
                "int8_acc2": acc2,
            })

        if ok and min_margin >= 40:
            return {
                "name": name,
                "attempt": attempt,
                "shift_l1": SHIFT_L1,
                "shift_l2": SHIFT_L2,
                "input_high": INPUT_HIGH,
                "input_low": INPUT_LOW,
                "w1": w1_q,
                "b1": b1_q,
                "w2": w2_q,
                "b2": b2_q,
                "w1_float": [[round(v, 4) for v in row] for row in w1],
                "b1_float": [round(v, 4) for v in b1],
                "w2_float": [round(v, 4) for v in w2],
                "b2_float": round(b2, 4),
                "min_margin": min_margin,
                "results": results,
            }

    raise RuntimeError(f"Failed to train and quantize {name} with strong margin.")


def pack_u32(b0: int, b1: int, b2: int, b3: int) -> int:
    return ((b3 & 0xFF) << 24) | ((b2 & 0xFF) << 16) | ((b1 & 0xFF) << 8) | (b0 & 0xFF)


def write_c_header(path: str, models):
    lines = [
        "#ifndef MLP_WEIGHTS_H",
        "#define MLP_WEIGHTS_H",
        "",
        "#include <stdint.h>",
        "",
        "/*",
        " * Auto-generated by train_mlp_xor.py",
        " * MLP 2-4-1 INT8 Fixed-Point Q2.5 (scale = 32, shift = 5)",
        " * Input encoding: logic 0 -> 0, logic 1 -> 32",
        " */",
        "",
        f"#define MLP_INPUT_LOW   ((int8_t){INPUT_LOW})",
        f"#define MLP_INPUT_HIGH  ((int8_t){INPUT_HIGH})",
        "",
        "typedef struct {",
        "    const char *name;",
        "    uint8_t shift_l1;",
        "    uint8_t shift_l2;",
        "    int8_t  w1[4][2];",
        "    int8_t  b1[4];",
        "    int8_t  w2[4];",
        "    int8_t  b2;",
        "    int8_t  expected_hidden[4][4];",
        "    int16_t expected_logit[4];",
        "    uint8_t expected_pred[4];",
        "} mlp_model_t;",
        "",
    ]

    for m in models:
        sym = f"MLP_MODEL_{m['name'].upper()}"
        w1 = m["w1"]
        b1 = m["b1"]
        w2 = m["w2"]
        b2 = m["b2"]
        res = m["results"]

        lines.append(f"static const mlp_model_t {sym} = {{")
        lines.append(f'    .name     = "{m["name"]}",')
        lines.append(f"    .shift_l1 = {m['shift_l1']},")
        lines.append(f"    .shift_l2 = {m['shift_l2']},")
        lines.append("    .w1 = {")
        for j in range(4):
            lines.append(f"        {{ {w1[j][0]:4d}, {w1[j][1]:4d} }},")
        lines.append("    },")
        lines.append(f"    .b1 = {{ {b1[0]:4d}, {b1[1]:4d}, {b1[2]:4d}, {b1[3]:4d} }},")
        lines.append(f"    .w2 = {{ {w2[0]:4d}, {w2[1]:4d}, {w2[2]:4d}, {w2[3]:4d} }},")
        lines.append(f"    .b2 = {b2:4d},")
        lines.append("    .expected_hidden = {")
        for r in res:
            h = r["int8_hidden"]
            lines.append(f"        {{ {h[0]:4d}, {h[1]:4d}, {h[2]:4d}, {h[3]:4d} }}, /* ({r['x0_bit']},{r['x1_bit']}) */")
        lines.append("    },")
        logits = ", ".join(f"{r['int8_logit']:5d}" for r in res)
        preds = ", ".join(f"{r['int8_pred']}" for r in res)
        lines.append(f"    .expected_logit = {{ {logits} }},")
        lines.append(f"    .expected_pred  = {{ {preds} }}")
        lines.append("};")
        lines.append("")

    lines.append("#endif /* MLP_WEIGHTS_H */")
    lines.append("")

    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))


def write_verilog_vectors(path: str, xor_m, xnor_m):
    def emit_model(prefix: str, m):
        w1 = m["w1"]
        b1 = m["b1"]
        w2 = m["w2"]
        b2 = m["b2"]
        cfg = ((m["shift_l2"] & 0xF) << 4) | (m["shift_l1"] & 0xF)
        w1_01 = pack_u32(w1[0][0], w1[0][1], w1[1][0], w1[1][1])
        w1_23 = pack_u32(w1[2][0], w1[2][1], w1[3][0], w1[3][1])
        b1_p = pack_u32(b1[0], b1[1], b1[2], b1[3])
        w2_p = pack_u32(w2[0], w2[1], w2[2], w2[3])
        b2_p = b2 & 0xFF

        out = [
            f"// --- {m['name']} model parameters (packed AXI4-Lite 32-bit words) ---",
            f"localparam [31:0] {prefix}_CFG   = 32'h{cfg:08X};",
            f"localparam [31:0] {prefix}_W1_01 = 32'h{w1_01:08X};",
            f"localparam [31:0] {prefix}_W1_23 = 32'h{w1_23:08X};",
            f"localparam [31:0] {prefix}_B1    = 32'h{b1_p:08X};",
            f"localparam [31:0] {prefix}_W2    = 32'h{w2_p:08X};",
            f"localparam [31:0] {prefix}_B2    = 32'h{b2_p:08X};",
        ]
        for idx, r in enumerate(m["results"]):
            inp = pack_u32(r["x0_q"], r["x1_q"], 0, 0)
            hid = pack_u32(r["int8_hidden"][0], r["int8_hidden"][1],
                           r["int8_hidden"][2], r["int8_hidden"][3])
            logit_u16 = r["int8_logit"] & 0xFFFF
            out.append(
                f"localparam [31:0] {prefix}_IN_{idx}     = 32'h{inp:08X}; "
                f"// ({r['x0_bit']},{r['x1_bit']})"
            )
            out.append(f"localparam [31:0] {prefix}_EXP_H_{idx}  = 32'h{hid:08X};")
            out.append(
                f"localparam signed [15:0] {prefix}_EXP_L_{idx} = 16'sh{logit_u16:04X}; "
                f"// {r['int8_logit']}"
            )
            out.append(f"localparam        {prefix}_EXP_Y_{idx}  = 1'b{r['int8_pred']};")
        out.append("")
        return out

    lines = [
        "// Auto-generated by train_mlp_xor.py - Golden test vectors for tb_mlp_xor_ip.v",
        "",
    ]
    lines.extend(emit_model("XOR", xor_m))
    lines.extend(emit_model("XNOR", xnor_m))

    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))


def print_report(m):
    print("=" * 72)
    print(f"MODEL: {m['name']} (2-4-1 MLP, INT8 Q2.5, shift={m['shift_l1']}, min_margin={m['min_margin']})")
    print("-" * 72)
    print(f"W1 (int8): {m['w1']}")
    print(f"B1 (int8): {m['b1']}")
    print(f"W2 (int8): {m['w2']}")
    print(f"B2 (int8): {m['b2']}")
    print("-" * 72)
    print(f"{'In':^7} | {'Target':^6} | {'Float Logit':>11} | {'Float Prob':>10} | {'INT8 Hidden':^19} | {'INT8 Logit':>10} | {'Pred':^4}")
    print("-" * 72)
    for r in m["results"]:
        inp_s = f"({r['x0_bit']},{r['x1_bit']})"
        hid_s = str(r["int8_hidden"])
        print(
            f"{inp_s:^7} | {r['target']:^6} | {r['float_logit']:11.4f} | "
            f"{r['float_prob']:10.4f} | {hid_s:^19} | {r['int8_logit']:10d} | {r['int8_pred']:^4}"
        )


def main():
    base_dir = os.path.dirname(os.path.abspath(__file__))
    gen_dir = os.path.join(base_dir, "generated")
    vitis_src_dir = os.path.abspath(os.path.join(base_dir, "..", "vitis_src"))
    os.makedirs(gen_dir, exist_ok=True)
    os.makedirs(vitis_src_dir, exist_ok=True)

    xor_data = [(0.0, 0.0, 0), (0.0, 1.0, 1), (1.0, 0.0, 1), (1.0, 1.0, 0)]
    xnor_data = [(0.0, 0.0, 1), (0.0, 1.0, 0), (1.0, 0.0, 0), (1.0, 1.0, 1)]

    xor_model = train_mlp(xor_data, "XOR")
    xnor_model = train_mlp(xnor_data, "XNOR")

    print_report(xor_model)
    print_report(xnor_model)

    # Save JSON files (used by send_weights_uart.py for Type B UART upload)
    with open(os.path.join(gen_dir, "weights_xor.json"), "w", encoding="utf-8") as f:
        json.dump(xor_model, f, indent=2)
    with open(os.path.join(gen_dir, "weights_xnor.json"), "w", encoding="utf-8") as f:
        json.dump(xnor_model, f, indent=2)

    # Save C header (both in python/generated and vitis_src)
    c_header_gen = os.path.join(gen_dir, "mlp_weights.h")
    c_header_vitis = os.path.join(vitis_src_dir, "mlp_weights.h")
    write_c_header(c_header_gen, [xor_model, xnor_model])
    write_c_header(c_header_vitis, [xor_model, xnor_model])

    # Save Verilog include for testbench
    vh_path = os.path.join(gen_dir, "tb_vectors.vh")
    write_verilog_vectors(vh_path, xor_model, xnor_model)

    print("=" * 72)
    print("Generated files:")
    print(f"  - {c_header_gen}")
    print(f"  - {c_header_vitis}")
    print(f"  - {vh_path}")
    print(f"  - {os.path.join(gen_dir, 'weights_xor.json')}")
    print(f"  - {os.path.join(gen_dir, 'weights_xnor.json')}")


if __name__ == "__main__":
    main()
