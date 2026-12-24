# ArtixVision-ISP-Flow 项目进度存档 (`PROGRESS.md`)

**最后更新时间**: 2026-12-24  
**当前里程碑**: **v1.0 全量 RTL + 板级外设模块 + Verilator 5.006 / cocotb 1.9.2 8/8 真实仿真全通过**

---

## 1. 全量验证闭环成绩单（21 个 SystemVerilog 文件，3,509 LOC）

| 验证维度 | 实测结果 |
| --- | --- |
| 静态规范审计 (`scripts/rtl_audit.py`) | **21 文件 / 3,509 LOC · 0 Errors / 0 Warnings**（15 条内联 SVA，6 处 `ASYNC_REG`） |
| Verilator 严格 Lint (`verilator --lint-only -Wall`) | **0 Errors**（含全部核心模块与 4 个板级外设模块） |
| 8 套真实闭环仿真 (`tb/run_all_sims.py`) | **8/8 PASS**：`test_async_fifo`、`test_skid_buffer`、`test_axilite_csr`、`test_axi4_arbiter`、`test_isp_pipeline`、`test_lk_flow`、`test_udp_stack`、`test_tmds_encoder` |
| Python/OpenCV 黄金模型实测 | 720p Demosaic PSNR **57.27 dB** · Gamma 误差 **0.00 LSB** · 光流延迟 **9.216 ms**（较 CPU 提速 **33.45×**） |
| 工程自评优化记录 (`docs/REVIEW_LOG.md`) | **3 轮评审，累计定位并修复 10 项真实硬件/CDC/仿真/CI 缺陷** |

## 2. 本轮新增板级外设 RTL（`rtl/board/`）

- `rtl/board/ov5640_sccb_init.sv`: 可综合 OV5640 720p60 Raw Bayer SCCB/I2C 初始化状态机
- `rtl/board/hdmi_timing_gen_720p.sv`: CEA-861 标准 720p60 (`1280×720@60Hz`, 74.25 MHz) 时序发生器
- `rtl/board/tmds_encoder.sv`: 纯 RTL DVI/HDMI 8b/10b 直流平衡 TMDS 编码器（已通过 `test_tmds_encoder` 256 像素直流平衡实测）
- `rtl/board/rgmii_gmii_bridge.sv`: 综合（Xilinx `IDDR`/`ODDR`）/ 仿真双模式 125 MHz RGMII-GMII 物理层桥

## 3. 上板冲刺最后两步（需本地 Vivado + 正点原子达芬奇板卡）

1. 对照《达芬奇之FPGA开发指南 V2.3》原理图补充 `constraints/davinci_xc7a35t_pins.xdc` 引脚号（如 `sys_clk`、OV5640、HDMI、RGMII），并在 Vivado 中例化 MMCM 与 MIG 7-Series DDR3 IP 接入 `artixvision_top.sv`。
2. 运行 `make bit` 生成比特流并提取 `build/reports/post_route_util.rpt` 与 `post_route_timing.rpt` 回填 `README.md`，最后用 `host_app/artixvision_host.py --split-screen` 录制板卡实拍演示 GIF。
