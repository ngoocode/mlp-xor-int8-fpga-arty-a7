# Thiết kế IP suy luận mạng nơ-ron MLP 2-4-1 INT8 giải bài toán XOR với trọng số nạp từ phần mềm trên kit FPGA Digilent Arty A7-35T

- **Sinh viên thực hiện:** Lê Văn Dương — MSSV: `DT070211`
- **Giảng viên hướng dẫn:** ThS. Nguyễn Thanh Ngọc
- **Công cụ & Phần cứng:** Xilinx Vivado & Vitis 2022.2, Digilent Arty A7-35T (`XC7A35TICSG324-1L`), Python 3 (thư viện chuẩn)
- **Video demo hoạt động thực tế:** [Xem trên YouTube](https://youtube.com/shorts/3wxQPRsvlRs)

## 1. Tổng quan thiết kế

Hệ thống được xây dựng theo mô hình đồng thiết kế phần cứng – phần mềm chạy đồng bộ trên miền xung nhịp `sys_clk = 100 MHz` từ IP Clocking Wizard (`clk_wiz_0`), tích hợp:

- **Lõi tính toán suy luận (`mlp_xor_core.v`):** Kiến trúc mạng đa tầng `MLP 2-4-1` dùng số nguyên có dấu `int8` theo chuẩn dấu phẩy tĩnh `Q2.5` (hệ số tỉ lệ `S = 32`, `shift_l1 = 5`, `shift_l2 = 5`), thiết kế pipeline 2 tầng dùng chung 2 bộ nhân `8×8` có dấu với máy trạng thái `12` trạng thái (`S_IDLE` đến `S_L2_OUT`), thực thi lớp ẩn 4 nơ-ron `ReLU` bão hòa `[0, 127]` và lớp ra tích lũy 24-bit bão hòa `int16` trong đúng `11` chu kỳ xung nhịp (`110 ns` tại `100 MHz`).
- **Lớp giao tiếp AXI4-Lite Slave (`mlp_xor_ip_v1_0.v`):** Đóng gói chuẩn IP `user.org:user:mlp_xor_ip:1.0`, cung cấp `12` thanh ghi 32-bit (`0x00–0x2C`), đóng gói 4 tham số `int8` vào mỗi thanh ghi 32-bit, hỗ trợ nạp động và đọc ngược toàn bộ `17` tham số trọng số, độ lệch (`W1`, `B1`, `W2`, `B2`) cùng cấu hình dịch bit mà không cần tổng hợp lại phần cứng.
- **Hệ thống SoC MicroBlaze (`system.bd`):** Tích hợp bộ xử lý mềm `microblaze_0` kèm `64 KB` BRAM nội bộ qua `ILMB/DLMB`, khối gỡ lỗi JTAG `mdm_1`, khối tăng tốc `mlp_xor_ip_0` (`0x0001_0000`), `axi_gpio_0` (`0x4000_0000`), `axi_uartlite_0` (`0x4060_0000`, `115200 bps`, `8N1`) và `axi_timer_0` (`0x41C0_0000`).
- **Phần mềm điều khiển & huấn luyện (`vitis_src/`, `python/`):** Chương trình Python `train_mlp_xor.py` huấn luyện lan truyền ngược, lượng tử hóa `Q2.5` (sai số logit cực đại `0,0589`) và sinh tự động `mlp_weights.h`, `tb_vectors.vh`; firmware C bare-metal trên Vitis hỗ trợ nạp trọng số từ mảng C tích hợp (Kiểu A), nạp trực tiếp `19` tham số từ PC qua UART (Kiểu B bằng `send_weights_uart.py`), chống dội công tắc phần mềm `25 ms` và đo chu kỳ tăng tốc thực tế.

## 2. Cấu trúc thư mục

```text
mlp-xor-int8-fpga-arty-a7/
├── ip_repo/mlp_xor_ip/                    # Custom IP AXI4-Lite đóng gói cho Vivado
│   ├── component.xml
│   ├── hdl/
│   │   ├── mlp_xor_core.v                 # Lõi tính toán pipeline 2 tầng (11 chu kỳ)
│   │   └── mlp_xor_ip_v1_0.v              # Giao diện AXI4-Lite Slave (12 thanh ghi)
│   ├── tb/
│   │   ├── tb_mlp_xor_core.v              # Unit testbench lõi tính toán (11/11 PASS)
│   │   ├── tb_mlp_xor_core_behav.wcfg     # Cấu hình sóng 20 tín hiệu lõi
│   │   ├── tb_mlp_xor_ip.v                # Full IP AXI4-Lite testbench (13/13 PASS)
│   │   └── tb_mlp_xor_ip_behav.wcfg       # Cấu hình sóng 20 tín hiệu toàn IP + AXI
│   └── xgui/                              # Tệp giao diện cấu hình IP Vivado
├── python/                                # Huấn luyện, lượng tử hóa Q2.5 & nạp UART
│   ├── train_mlp_xor.py
│   ├── send_weights_uart.py
│   └── generated/                         # mlp_weights.h, tb_vectors.vh, JSON trọng số
├── vitis_src/                             # Phần mềm điều khiển C bare-metal (Vitis 2022.2)
│   ├── main.c                             # Tự kiểm tra, Menu UART, quét SW chống dội 25 ms
│   ├── mlp_xor_driver.h
│   ├── mlp_xor_driver.c                   # Driver AXI4-Lite & hàm tham chiếu phần mềm
│   └── mlp_weights.h
├── scripts/                               # 9 script Tcl tự động hóa Vivado / Vitis / XSim
└── docs/images/                           # Ảnh sơ đồ khối, mô phỏng XSim, Vivado & kiểm thử kit
```

## 3. Ánh xạ điều khiển trên kit Arty A7-35T & Bản đồ thanh ghi IP

### 3.1. Ánh xạ ngoại vi trên bo mạch Arty A7-35T

| Ngoại vi | Chức năng |
| :--- | :--- |
| `SW0` | Ngõ vào `x0` (`0` ứng với `0`; `1` ứng với `+32` theo chuẩn `Q2.5`) |
| `SW1` | Ngõ vào `x1` (`0` ứng với `0`; `1` ứng với `+32` theo chuẩn `Q2.5`) |
| `SW2` | Chuyển bộ trọng số nạp động (`0`: mô hình `XOR`; `1`: mô hình `XNOR`) |
| `SW3` | Dự phòng (được lọc qua mặt nạ `0x7U`) |
| `LD4` (bit `0`) | Hiển thị nhãn dự đoán `y_pred` (sáng ứng với `1`, tắt ứng với `0`) |
| `LD5` (bit `1`) | Chỉ báo trạng thái ngõ vào `x0` (`SW0`) |
| `LD6` (bit `2`) | Chỉ báo trạng thái ngõ vào `x1` (`SW1`) |
| `LD7` (bit `3`) | Chỉ báo mô hình đang nạp (tắt khi chạy `XOR`; sáng khi chạy `XNOR` hoặc nạp UART) |
| `USB-UART` | Giao tiếp Serial `115200 bps`, `8N1`: Menu phím `1`, `2`, `t`, `d`, `h` và nạp 19 tham số qua phím `w` |

### 3.2. Bản đồ 12 thanh ghi AXI4-Lite (`0x0001_0000`)

| Offset | Tên thanh ghi | Quyền | Phân bố bit và chức năng |
| :--- | :--- | :---: | :--- |
| `0x00` | `REG_CTRL` | W | `[0]=START` tự xóa sau 1 chu kỳ; `[1]=SOFT_RST` đặt lại mềm lõi tính toán |
| `0x04` | `REG_STATUS` | RO | `[0]=DONE`; `[1]=BUSY`; `[31:16]=IP_ID` (`0x4D58` = `"MX"`) |
| `0x08` | `REG_CONFIG` | R/W | `[3:0]=SHIFT_L1` (mặc định `5`); `[7:4]=SHIFT_L2` (mặc định `5`) |
| `0x0C` | `REG_INPUT` | R/W | `[7:0]=x0` (`int8`); `[15:8]=x1` (`int8`) |
| `0x10` | `REG_W1_01` | R/W | Đóng gói `W1[0][0]`, `W1[0][1]`, `W1[1][0]`, `W1[1][1]` |
| `0x14` | `REG_W1_23` | R/W | Đóng gói `W1[2][0]`, `W1[2][1]`, `W1[3][0]`, `W1[3][1]` |
| `0x18` | `REG_B1` | R/W | Đóng gói `B1[0]`, `B1[1]`, `B1[2]`, `B1[3]` |
| `0x1C` | `REG_W2` | R/W | Đóng gói `W2[0]`, `W2[1]`, `W2[2]`, `W2[3]` |
| `0x20` | `REG_B2` | R/W | `[7:0]=B2` (`int8`), các bit `[31:8]=0` |
| `0x24` | `REG_OUTPUT` | RO | `[0]=y_pred`; `[31:16]=y_logit` (`int16` có dấu) |
| `0x28` | `REG_HIDDEN` | RO | Đóng gói 4 ngõ ra lớp ẩn `h0`, `h1`, `h2`, `h3` |
| `0x2C` | `REG_CYCLES` | RO | `[31:0]=cycle_count` đếm độ trễ suy luận lõi (`11` chu kỳ) |

## 4. Kết quả mô phỏng & kiểm thử thực tế

### 4.1. Mô phỏng hành vi (Vivado XSim — 24/24 PASS)

Hai testbench tự kiểm tra sử dụng chung bộ vector chuẩn `python/generated/tb_vectors.vh` xác minh khớp `100%` từng bit với mô hình số nguyên Python tại tần số `100 MHz`:

- **Kiểm thử đơn vị lõi (`ip_repo/mlp_xor_ip/tb/tb_mlp_xor_core.v`):** Đạt `11/11 PASS` (`err_cnt = 0` tại `2.115 ns`), gồm 4 tổ hợp `XOR`, 4 tổ hợp `XNOR` đổi trọng số động (`w1_00` chuyển `-92 → -39 → 127 → -92`), 1 trường hợp biên kiểm tra cắt âm `ReLU` (`h1 = 0`) kết hợp bão hòa trần `+127` (`h0 = 127`, `y_logit = 127`), và 2 phép kiểm tra `soft_rst` giữa chừng cùng phục hồi.
- **Kiểm thử toàn khối IP qua AXI4-Lite (`ip_repo/mlp_xor_ip/tb/tb_mlp_xor_ip.v`):** Đạt `13/13 PASS` (`err_cnt = 0` tại `5.015 ns`), gồm kiểm tra `IP_ID = 0x4D58`, phản hồi `BRESP/RRESP = 2'b00`, ghi và đọc ngược đủ 6 thanh ghi cấu hình/trọng số (`0x08–0x20`) cho `XOR` và nạp đè `XNOR` không reset `aresetn`, đủ 8 tổ hợp `XOR`/`XNOR`, và kiểm tra lệnh `SOFT_RST` qua `REG_CTRL = 0x02` xóa sạch lõi nhưng vẫn giữ nguyên thanh ghi trọng số.

#### Toàn cảnh mô phỏng đơn vị lõi `mlp_xor_core` (`11/11 PASS`, `2.115 ns`)
![Mô phỏng toàn cảnh lõi mlp_xor_core](docs/images/TH0_waveform_core.png)

#### Phóng to một chu trình suy luận `XOR (0,1)` theo pipeline `11` chu kỳ (`state: 0 → 11 → 0`)
![Phóng to pipeline 11 chu kỳ lõi mlp_xor_core](docs/images/TH0_waveform_core_zoom.png)

#### Toàn cảnh mô phỏng toàn khối IP `mlp_xor_ip_v1_0` qua bus AXI4-Lite (`13/13 PASS`, `5.015 ns`)
![Mô phỏng toàn cảnh IP AXI4-Lite](docs/images/TH0_waveform_ip.png)

#### Phóng to giao dịch AXI4-Lite pha `CHK_ID` (`0x04 → 0x4D580000`) và `LOAD_XOR` (`0x08–0x20`)
![Phóng to giao dịch AXI4-Lite](docs/images/TH0_waveform_ip_zoom.png)

---

### 4.2. Tổng hợp hệ thống, tài nguyên và định thời (Vivado 2022.2)

Sau bước tối ưu hóa kiến trúc pipeline 2 tầng dùng chung 2 bộ nhân `int8`, tài nguyên khối `mlp_xor_ip_0` giảm từ `873 LUT` xuống `636 LUT` (`-27,1%`), khắc phục hoàn toàn vi phạm định thời (`WNS` cải thiện từ `-3,519 ns` lên `+0,969 ns`, `0 / 6.748` điểm vi phạm tại `100 MHz`, tần số tối đa ước tính `Fmax ≈ 110,73 MHz`).

| Thành phần | Slice LUTs | Flip-Flops | RAMB36 | DSP48E1 |
| :--- | :---: | :---: | :---: | :---: |
| **Toàn hệ thống SoC (`xc7a35ticsg324-1L`)** | `2.366 / 20.800` (`11,38%`) | `2.122 / 41.600` (`5,10%`) | `16 / 50` (`32,00%`) | `0 / 90` (`0%`) |
| Riêng `mlp_xor_ip_0` (`u_core` + AXI4-Lite) | `636` (`3,06%`) | `482` (`1,16%`) | `0` | `0` |
| `microblaze_0` | `1.049` | `934` | `0` | `0` |

#### Sơ đồ Block Design hệ thống SoC (`system.bd`) và phân bố địa chỉ Address Editor
![Sơ đồ Block Design trên Vivado 2022.2](docs/images/bd_system.png)

![Cấu hình Address Editor trên Vivado 2022.2](docs/images/vivado_address_editor.png)

#### Báo cáo tài nguyên phân cấp và định thời sau bố trí nối dây (`100 MHz`)
![Báo cáo tài nguyên Vivado](docs/images/vivado_utilization.png)

![Báo cáo định thời 100 MHz trên Vivado](docs/images/vivado_timing.png)

---

### 4.3. Kiểm thử thực tế trên phần cứng

#### Video demo hoạt động thực tế
Xem trực tiếp video kiểm thử 4 kịch bản thực tế (chế độ `XOR` qua `SW0–SW1`, chuyển trọng số động `XNOR` qua `SW2`, huấn luyện mới & nạp cổng `AND` từ Python qua UART, đọc ngược thanh ghi `d` & bắt lỗi `w`) trên YouTube:
- Liên kết YouTube: **[IP suy luận mạng nơ-ron MLP 2-4-1 INT8 giải bài toán XOR trên kit Arty A7-35T](https://youtube.com/shorts/3wxQPRsvlRs)**

#### Tổng hợp hiệu năng đo thực tế bằng `axi_timer_0` tại `100 MHz`

| Mô hình | Lõi IP (chu kỳ) | HW + AXI (chu kỳ) | SW MicroBlaze `-O2` (chu kỳ) | Tăng tốc HW + AXI | Tăng tốc Lõi IP |
| :---: | :---: | :---: | :---: | :---: | :---: |
| `XOR` | `11` (`110 ns`) | `159` (`1,59 us`) | `829` (`8,29 us`) | `5,21x` | `75,36x` |
| `XNOR` | `11` (`110 ns`) | `159` (`1,59 us`) | `796` (`7,96 us`) | `5,01x` | `72,36x` |
| `AND` | `11` (`110 ns`) | `159` (`1,59 us`) | `811` (`8,11 us`) | `5,10x` | `73,73x` |

---

#### Trường hợp 1: Tự kiểm tra khi khởi động (`IP_ID = 0x4D58`) và đo tăng tốc HW / SW (Kiểu A)

| Nhật ký khởi động & Benchmark `XOR` / `XNOR` (`4/4 PASS`) | Bảng lệnh tương tác Menu UART |
| :---: | :---: |
| ![TH1 Boot 1](docs/images/TH1_boot_1.png) | ![TH1 Boot 2](docs/images/TH1_boot_2.png) |

#### Trường hợp 2: Kiểm thử các lệnh tương tác qua Menu UART (`d`, `2`, `d`, `1`, `t`, `h`)

| Đọc ngược thanh ghi & chuyển mô hình `XOR` / `XNOR` | Chạy lại tự kiểm tra `t` và in Menu `h` |
| :---: | :---: |
| ![TH2 Menu 1](docs/images/TH2_menu_1.png) | ![TH2 Menu 2](docs/images/TH2_menu_2.png) |

#### Trường hợp 3a: Kiểm thử Switch & LED chế độ `XOR` (`SW2 = 0`, `LD7` tắt, chống dội `25 ms`)

![Nhật ký Serial chế độ XOR](docs/images/TH3a_log_xor.png)

| `SW = (0,0)` — `LD4 = 0` (`0x0`) | `SW = (1,0)` — `LD4 = 1` (`0x3`) | `SW = (0,1)` — `LD4 = 1` (`0x5`) | `SW = (1,1)` — `LD4 = 0` (`0x6`) |
| :---: | :---: | :---: | :---: |
| ![TH3a 00](docs/images/TH3a_sw00.jpg) | ![TH3a 10](docs/images/TH3a_sw10.jpg) | ![TH3a 01](docs/images/TH3a_sw01.jpg) | ![TH3a 11](docs/images/TH3a_sw11.jpg) |

#### Trường hợp 3b: Đổi trọng số động sang chế độ `XNOR` (`SW2 = 1`, `LD7` sáng, `LD4` đảo trạng thái)

![Nhật ký Serial chế độ XNOR](docs/images/TH3b_log_xnor.png)

| `SW = (0,0)` — `LD4 = 1` (`0x9`) | `SW = (0,1)` — `LD4 = 0` (`0xC`) | `SW = (1,0)` — `LD4 = 0` (`0xA`) | `SW = (1,1)` — `LD4 = 1` (`0xF`) |
| :---: | :---: | :---: | :---: |
| ![TH3b 00](docs/images/TH3b_sw00.jpg) | ![TH3b 01](docs/images/TH3b_sw01.jpg) | ![TH3b 10](docs/images/TH3b_sw10.jpg) | ![TH3b 11](docs/images/TH3b_sw11.jpg) |

#### Trường hợp 4: Nạp trọng số động từ PC qua UART (Kiểu B — cổng `AND` và `XNOR`)

| Python huấn luyện mới & truyền cổng `AND` (`4/4 PASS`) | Nhập thủ công `19` tham số `XNOR` qua phím `w` (`4/4 PASS`) |
| :---: | :---: |
| ![TH4a UART AND](docs/images/TH4a_uart_and.png) | ![TH4b UART XNOR](docs/images/TH4b_uart_xnor.png) |

#### Trường hợp 5: Bắt lỗi định dạng UART (`WEIGHTS_ERR`) và bảo toàn thanh ghi trọng số cũ

![TH5 Error Test](docs/images/TH5_error_test.png)
