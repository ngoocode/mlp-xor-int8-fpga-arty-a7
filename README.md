# Thiết kế IP suy luận mạng nơ-ron MLP 2-4-1 INT8 giải bài toán XOR trên FPGA Digilent Arty A7-35T

Khối tăng tốc phần cứng **Custom IP AXI4-Lite (`mlp_xor_ip`)** suy luận mạng nơ-ron đa tầng **MLP 2-4-1 số nguyên có dấu `int8` (Q2.5)** với **trọng số nạp động từ phần mềm**, tích hợp trên hệ thống SoC dùng bộ xử lý mềm **MicroBlaze (100 MHz)** trên kit **Digilent Arty A7-35T (`xc7a35ticsg324-1L`)** bằng **Vivado & Vitis 2022.2**.

- **Tác giả:** Lê Văn Dương – `DT070211` (Khoa Điện tử - Vi mạch, Học viện Kỹ thuật Mật mã)
- **Môn học:** Đồ án môn học Hệ thống nhúng
- **Giảng viên hướng dẫn:** ThS. Nguyễn Thanh Ngọc

---

## 🎥 Video Demo Hoạt Động Thực Tế

[![Xem video demo trên YouTube](https://img.youtube.com/vi/3wxQPRsvlRs/hqdefault.jpg)](https://youtube.com/shorts/3wxQPRsvlRs)

👉 **Xem trực tiếp tại YouTube:** https://youtube.com/shorts/3wxQPRsvlRs

Nội dung demo trên kit **Digilent Arty A7-35T**:
1. **Trường hợp 1:** Kiểm thử suy luận chế độ **XOR** trực tiếp qua Switch (`SW0`, `SW1`) và LED (`LD4` hiển thị `y_pred`, `SW2 = 0`, chống dội phần mềm 25 ms).
2. **Trường hợp 2:** Đổi trọng số động sang chế độ **XNOR** bằng công tắc `SW2 = 1` (`LD7` sáng, `LD4` đảo trạng thái).
3. **Trường hợp 3:** Huấn luyện mới mô hình cổng **AND** bằng Python và truyền trực tiếp 19 tham số `int8` qua **UART** xuống FPGA (`4/4 PASS`, biến đổi đèn LED thành cổng AND không cần nạp lại bitstream).
4. **Trường hợp 4:** Đọc ngược thanh ghi trọng số trực tiếp từ IP (`d`) và kiểm thử bắt lỗi nhập liệu sai định dạng (`w` → `WEIGHTS_ERR`, bảo toàn trọng số cũ).

---

## 📐 Kiến trúc hệ thống SoC & Custom IP `mlp_xor_ip`

Hệ thống áp dụng mô hình đồng thiết kế phần cứng – phần mềm (HW/SW Co-design) chạy đồng bộ ở **100 MHz**:
- **Lõi tính toán `mlp_xor_core.v`:** kiến trúc **pipeline 2 tầng** dùng chung 2 bộ nhân có dấu 8-bit (`12 trạng thái FSM`), thực thi đầy đủ Lớp ẩn (4 nơ-ron ReLU + dịch phải `shift_l1` + bão hòa `[0, 127]`) và Lớp ra (1 nơ-ron tích lũy 24-bit + dịch phải số học `shift_l2` + bão hòa `int16` + so ngưỡng dấu) trong đúng **11 chu kỳ xung nhịp (110 ns @ 100 MHz)**.
- **Giao diện `mlp_xor_ip_v1_0.v`:** chuẩn **AXI4-Lite Slave 32-bit**, 12 thanh ghi (`0x00`–`0x2C`), đóng gói 4 tham số `int8` vào mỗi thanh ghi 32-bit, hỗ trợ ghi và đọc ngược toàn bộ trọng số/cấu hình.
- **Hệ thống SoC trên Vivado 2022.2:** `microblaze_0` (64 KB BRAM nội bộ qua ILMB/DLMB), `mlp_xor_ip_0` (`0x0001_0000`), `axi_gpio_0` (`0x4000_0000`), `axi_uartlite_0` (`0x4060_0000`, 115200 bps 8N1), `axi_timer_0` (`0x41C0_0000`).

![Sơ đồ Block Design hệ thống SoC trên Vivado 2022.2](docs/images/bd_system.png)

### Bản đồ 12 thanh ghi AXI4-Lite (`mlp_xor_ip`)

| Offset | Tên thanh ghi | Quyền | Chức năng |
| :---: | :--- | :---: | :--- |
| `0x00` | `REG_CTRL` | W | `[0]=START` (tự xóa), `[1]=SOFT_RST` (reset mềm lõi) |
| `0x04` | `REG_STATUS` | RO | `[0]=DONE`, `[1]=BUSY`, `[31:16]=IP_ID` (`0x4D58` = `"MX"`) |
| `0x08` | `REG_CONFIG` | R/W | `[3:0]=SHIFT_L1` (mặc định `5`), `[7:4]=SHIFT_L2` (mặc định `5`) |
| `0x0C` | `REG_INPUT` | R/W | `[7:0]=x0` (`int8`), `[15:8]=x1` (`int8`) |
| `0x10` | `REG_W1_01` | R/W | Đóng gói `W1[0][0]`, `W1[0][1]`, `W1[1][0]`, `W1[1][1]` |
| `0x14` | `REG_W1_23` | R/W | Đóng gói `W1[2][0]`, `W1[2][1]`, `W1[3][0]`, `W1[3][1]` |
| `0x18` | `REG_B1` | R/W | Đóng gói `B1[0]..B1[3]` |
| `0x1C` | `REG_W2` | R/W | Đóng gói `W2[0]..W2[3]` |
| `0x20` | `REG_B2` | R/W | `[7:0]=B2` (`int8`) |
| `0x24` | `REG_OUTPUT` | RO | `[0]=y_pred`, `[31:16]=y_logit` (`int16` có dấu) |
| `0x28` | `REG_HIDDEN` | RO | Đóng gói 4 đầu ra lớp ẩn `h0..h3` |
| `0x2C` | `REG_CYCLES` | RO | Bộ đếm chu kỳ suy luận lõi (`11` chu kỳ) |

---

## 🧪 Kết quả mô phỏng RTL (Vivado XSim — 24/24 PASS)

Cả hai cấp testbench tự kiểm tra đều khớp **100% bit-exact** với mô hình số nguyên Q2.5 trên Python (`0 lỗi`):
- **Unit Test lõi (`tb_mlp_xor_core.v`):** **11/11 PASS** (4 case XOR, 4 case XNOR đổi trọng số động, 1 case biên cắt âm ReLU & bão hòa `+127`, 2 case `soft_rst` giữa chừng + phục hồi).
- **Full IP AXI4-Lite (`tb_mlp_xor_ip.v`):** **13/13 PASS** (`IP_ID = 0x4D58`, kiểm tra `BRESP/RRESP = OKAY`, ghi & đọc ngược đủ 6 thanh ghi cho XOR/XNOR không reset, 4 case XOR, 4 case XNOR, lệnh `SOFT_RST` qua `REG_CTRL = 0x02` giữ nguyên trọng số + phục hồi).

| Toàn cảnh lõi (`11/11 PASS`) | Phóng to pipeline `XOR (0,1)` (`state 0→11`) |
| :---: | :---: |
| ![Core TB Overview](docs/images/TH0_waveform_core.png) | ![Core TB Zoom](docs/images/TH0_waveform_core_zoom.png) |

| Toàn cảnh IP AXI4-Lite (`13/13 PASS`) | Phóng to giao dịch AXI4-Lite (`CHK_ID` & `LOAD_XOR`) |
| :---: | :---: |
| ![IP TB Overview](docs/images/TH0_waveform_ip.png) | ![IP TB Zoom](docs/images/TH0_waveform_ip_zoom.png) |

---

## 📊 Tài nguyên, Định thời & Hiệu năng thực tế trên Arty A7-35T

### Tài nguyên sử dụng (Post-Implementation trên `xc7a35ticsg324-1L`)

| Thành phần | Slice LUTs | Flip-Flops | RAMB36 | DSP48E1 |
| :--- | :---: | :---: | :---: | :---: |
| **Toàn hệ thống SoC** | **2.366 / 20.800 (11,38%)** | **2.122 / 41.600 (5,10%)** | **16 / 50 (32,0%)** | **0 / 90 (0%)** |
| Riêng `mlp_xor_ip_0` (Core + AXI) | **636 (3,06%)** | **482 (1,16%)** | 0 | 0 |
| `microblaze_0` | 1.049 | 934 | 0 | 0 |

### Định thời ở 100 MHz (`T_clk = 10,000 ns`)
- **WNS (Setup):** `+0,969 ns` (`0 / 6.748` điểm vi phạm) | **WHS (Hold):** `+0,030 ns` | **WPWS:** `+3,000 ns`
- **Tần số hoạt động tối đa ước tính:** `Fmax ≈ 110,73 MHz`

| Báo cáo tài nguyên Vivado | Báo cáo định thời 100 MHz |
| :---: | :---: |
| ![Utilization](docs/images/vivado_utilization.png) | ![Timing](docs/images/vivado_timing.png) |

### Hiệu năng đo thực tế bằng `axi_timer_0` (100 MHz)

| Mô hình | Lõi IP (chu kỳ) | HW + AXI (chu kỳ) | SW MicroBlaze `-O2` (chu kỳ) | Tăng tốc HW+AXI | Tăng tốc Lõi IP |
| :---: | :---: | :---: | :---: | :---: | :---: |
| **XOR** | 11 (110 ns) | 159 (1,59 µs) | 829 (8,29 µs) | **5,21×** | **75,36×** |
| **XNOR** | 11 (110 ns) | 159 (1,59 µs) | 796 (7,96 µs) | **5,01×** | **72,36×** |
| **AND** | 11 (110 ns) | 159 (1,59 µs) | 811 (8,11 µs) | **5,10×** | **73,73×** |

| Tự kiểm tra khởi động & Benchmark (`COM14`) | Huấn luyện & nạp cổng AND qua UART |
| :---: | :---: |
| ![Boot Self-Test](docs/images/TH1_boot_1.png) | ![UART AND Reload](docs/images/TH4a_uart_and.png) |

---

## 📁 Cấu trúc thư mục

```text
mlp-xor-int8-fpga-arty-a7/
├── ip_repo/mlp_xor_ip/
│   ├── component.xml                      # Metadata đóng gói Custom IP Vivado
│   ├── hdl/
│   │   ├── mlp_xor_core.v                 # Lõi tính toán pipeline 2 tầng 11 chu kỳ
│   │   └── mlp_xor_ip_v1_0.v              # Giao diện AXI4-Lite Slave (12 thanh ghi)
│   ├── tb/
│   │   ├── tb_mlp_xor_core.v              # Unit testbench lõi (11/11 PASS)
│   │   ├── tb_mlp_xor_core_behav.wcfg     # Cấu hình sóng 20 tín hiệu lõi
│   │   ├── tb_mlp_xor_ip.v                # Full AXI4-Lite IP testbench (13/13 PASS)
│   │   └── tb_mlp_xor_ip_behav.wcfg       # Cấu hình sóng 20 tín hiệu IP + AXI
│   └── xgui/                              # Giao diện cấu hình IP trên Vivado
├── python/
│   ├── train_mlp_xor.py                   # Huấn luyện MLP 2-4-1 & lượng tử hóa Q2.5
│   ├── send_weights_uart.py               # Huấn luyện mới & nạp trọng số động qua UART
│   └── generated/                         # mlp_weights.h, tb_vectors.vh, JSON trọng số
├── vitis_src/
│   ├── main.c                             # Ứng dụng C bare-metal (Menu UART + chống dội 25ms)
│   ├── mlp_xor_driver.h / .c              # Trình điều khiển AXI4-Lite & hàm tham chiếu SW
│   └── mlp_weights.h                      # Mảng trọng số Q2.5 sinh từ Python
├── scripts/                               # 9 script Tcl tự động build Vivado / Vitis / XSim
└── docs/images/                           # Ảnh sơ đồ khối, dạng sóng và kết quả đo kiểm
```

---

## 🚀 Hướng dẫn tái dựng & chạy nhanh

1. **Huấn luyện và sinh bộ trọng số lượng tử hóa `int8` Q2.5 (không cần gói ngoài):**
   ```bash
   python python/train_mlp_xor.py
   ```
2. **Đóng gói IP, tạo hệ thống SoC và sinh bitstream trên Vivado 2022.2:**
   ```bash
   vivado -mode batch -source scripts/package_ip.tcl
   vivado -mode batch -source scripts/build_soc_arty35t.tcl
   ```
3. **Chạy mô phỏng RTL kiểm chứng 24/24 PASS trên Vivado XSim:**
   ```bash
   vivado -mode batch -source scripts/create_sim_proj.tcl
   ```
4. **Biên dịch firmware MicroBlaze trên Vitis 2022.2 & nạp động cổng AND qua UART:**
   ```bash
   python python/send_weights_uart.py --port COM3 --task and
   ```
