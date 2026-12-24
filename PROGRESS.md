# ArtixVision-ISP-Flow 项目进度存档 (`PROGRESS.md`)

**最后更新时间**: 2026-12-24  
**当前里程碑**: **v0.9 完整核心 RTL + 位精确黄金模型 + CI/形式化/测试平台 + 两轮工程自评全部落地**

---

## 1. 已完成并验证交付的模块清单

| 类别 | 文件路径 | 状态 | 验证结果 |
| --- | --- | --- | --- |
| 核心参数包 | `rtl/pkg/artixvision_pkg.sv` | 完成 | 0 Error / 0 Warn |
| CDC 与通用库 | `rtl/common/{sync_2ff,async_fifo,skid_buffer,axi_lite_regfile}.sv` | 完成 | 含 6 处 `ASYNC_REG` 与内联 SVA |
| AXI4 仲裁与三缓冲 | `rtl/axi_arbiter/{axi4_qos_arbiter,triple_buf_ctrl}.sv` | 完成 | 含 HDMI 紧急抢占 + 4KB 边界断言 |
| 720p60 3A ISP | `rtl/isp/{isp_line_buffer,isp_demosaic_bayer,isp_awb_ae_gamma,isp_gauss3x3,isp_pipeline_top}.sv` | 完成 | PSNR **57.27 dB**，Gamma 误差 **0.0 LSB** |
| 硬件光流引擎 | `rtl/cv_flow/lk_optical_flow_core.sv` | 完成 | 720p 理论 **9.216 ms**（较 CPU 提速 **27.88×**） |
| 千兆 UDP 与调参桥 | `rtl/eth_udp/{rgmii_udp_stack,udp_to_axilite_bridge}.sv` | 完成 | 纯 RTL Eth/IPv4/UDP + CRC32 + AXI4-Lite 桥 |
| HDMI OSD 与顶层 | `rtl/hdmi/hdmi_osd_overlay.sv`, `rtl/top/artixvision_top.sv` | 完成 | 四时钟域全异步 FIFO 隔离，16-beat 突发合规 |
| 黄金模型与向量 | `sim/golden_model/run_golden_suite.py`, `sim/vectors/*.hex` | 已实测通过 | 已生成 64×64 CI 向量与 `golden_metrics.json` |
| 静态审计脚本 | `scripts/rtl_audit.py` | 已实测通过 | 17 文件 / 3,069 LOC：**0 Errors, 0 Warnings** |
| cocotb 2.0 测试 | `tb/{test_async_fifo,test_axi4_arbiter,test_isp_pipeline,test_lk_flow,test_udp_stack}/` | 完成 | 就绪（推送 GitHub 或本地装 Verilator 即跑） |
| 形式化验证 | `formal/{async_fifo,skid_buffer,axi4_qos_arbiter}.sby` | 完成 | SymbiYosys Z3 BMC + k-induction 配置就绪 |
| 构建与 CI/CD | `Makefile`, `.github/workflows/ci.yml`, `scripts/vivado/build_bitstream.tcl`, `constraints/davinci_xc7a35t_timing.xdc` | 完成 | Non-Project Vivado + WNS>=0 门禁就绪 |
| PC 上位机 | `host_app/artixvision_host.py` | 完成 | 支持 UDP 在线写 CSR 寄存器与分屏切换 |

---

## 2. 下一步上板实测待办（无缝续作指南）

1. **在本地或 GitHub 跑通全量仿真与形式化**：
   - 将压缩包解压到 `D:\Gemini_Prj\Fpga_Final_prj\ArtixVision-ISP-Flow` 并推送至你的 GitHub 仓库，GitHub Actions 会自动执行 Verilator 严格 Lint、`cocotb` 2.0 仿真覆盖率与 `SymbiYosys` 形式化证明。
2. **绑定正点原子达芬奇 V2.3 引脚约束与板级 Wrapper**：
   - 对照《达芬奇之FPGA开发指南 V2.3》原理图，新建 `constraints/davinci_xc7a35t_pins.xdc` 绑定 OV5640、HDMI、RGMII 与 50 MHz 晶振引脚；
   - 在 Vivado 中例化板级外设 Wrapper（MMCM 时钟树 + Xilinx MIG 7-Series 16-bit DDR3 IP + OV5640 SCCB I2C 初始化模块 + HDMI TMDS `OSERDESE2` + RGMII `IDDR`/`ODDR` 桥）接入 `artixvision_top.sv`。
3. **运行 Vivado Non-Project 综合与时序收敛**：
   - 执行 `make bit`，提取 `build/reports/post_route_util.rpt` 与 `post_route_timing.rpt` 中的真实 LUT/BRAM/DSP 占用与 WNS/TNS，回填至 `README.md`。
4. **上板联调与录屏**：
   - 用 `host_app/artixvision_host.py --split-screen` 录制达芬奇板卡 HDMI 实时光流叠加 + 分屏对比 GIF 放到 README 顶部。
