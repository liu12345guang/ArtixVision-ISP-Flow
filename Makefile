# ============================================================================
# ArtixVision-ISP-Flow Top-Level Makefile
# Targets: lint, sim, formal, golden, synth, impl, bit, clean
# ============================================================================

SHELL := /bin/bash
PROJECT := artixvision_top
PART    := xc7a35tfgg484-2
BUILD_DIR := build
RTL_DIR   := rtl

RTL_SRCS := \
	$(RTL_DIR)/pkg/artixvision_pkg.sv \
	$(RTL_DIR)/common/sync_2ff.sv \
	$(RTL_DIR)/common/async_fifo.sv \
	$(RTL_DIR)/common/skid_buffer.sv \
	$(RTL_DIR)/common/axi_lite_regfile.sv \
	$(RTL_DIR)/axi_arbiter/axi4_qos_arbiter.sv \
	$(RTL_DIR)/axi_arbiter/triple_buf_ctrl.sv \
	$(RTL_DIR)/isp/isp_line_buffer.sv \
	$(RTL_DIR)/isp/isp_demosaic_bayer.sv \
	$(RTL_DIR)/isp/isp_awb_ae_gamma.sv \
	$(RTL_DIR)/isp/isp_gauss3x3.sv \
	$(RTL_DIR)/isp/isp_pipeline_top.sv \
	$(RTL_DIR)/cv_flow/lk_optical_flow_core.sv \
	$(RTL_DIR)/eth_udp/rgmii_udp_stack.sv \
	$(RTL_DIR)/eth_udp/udp_to_axilite_bridge.sv \
	$(RTL_DIR)/hdmi/hdmi_osd_overlay.sv \
	$(RTL_DIR)/top/artixvision_top.sv

.PHONY: all audit lint golden sim formal synth impl bit clean

all: audit golden

# Static RTL hygiene audit (works offline with Python 3)
audit:
	@echo "[AUDIT] Running static RTL audit..."
	python3 scripts/rtl_audit.py --rtl-dir $(RTL_DIR)

# Verilator & Verible Lint (CI / local with open-source EDA tools)
lint:
	@echo "[LINT] Running Verilator strict lint..."
	verilator --lint-only -Wall -Werror -Wno-DECLFILENAME \
		--timing --sv -I$(RTL_DIR)/pkg $(RTL_SRCS) --top-module $(PROJECT)
	@if command -v verible-verilog-lint >/dev/null 2>&1; then \
		echo "[LINT] Running Verible style lint..."; \
		verible-verilog-lint --rules=-line-length $(RTL_SRCS); \
	fi

# Bit-accurate Python/OpenCV fixed-point golden model & test vectors
golden:
	@echo "[GOLDEN] Running bit-accurate ISP & Optical Flow golden models..."
	python3 sim/golden_model/run_golden_suite.py --out-dir sim/vectors

# cocotb 2.0 + Verilator closed-loop simulation
sim: golden
	@echo "[SIM] Running cocotb regression suite..."
	$(MAKE) -C tb/test_async_fifo SIM=verilator
	$(MAKE) -C tb/test_axi4_arbiter SIM=verilator
	$(MAKE) -C tb/test_isp_pipeline SIM=verilator
	$(MAKE) -C tb/test_lk_flow SIM=verilator
	$(MAKE) -C tb/test_udp_stack SIM=verilator

# SymbiYosys formal verification for CDC FIFO, Skid Buffer, and AXI4 Arbiter
formal:
	@echo "[FORMAL] Running SymbiYosys proofs..."
	sby -f formal/async_fifo.sby
	sby -f formal/skid_buffer.sby
	sby -f formal/axi4_qos_arbiter.sby

# Vivado Non-Project Mode Synthesis, Implementation & Bitstream
synth:
	mkdir -p $(BUILD_DIR)
	vivado -mode batch -source scripts/vivado/build_bitstream.tcl -tclargs synth $(PART) $(BUILD_DIR)

impl:
	mkdir -p $(BUILD_DIR)
	vivado -mode batch -source scripts/vivado/build_bitstream.tcl -tclargs impl $(PART) $(BUILD_DIR)

bit:
	mkdir -p $(BUILD_DIR)
	vivado -mode batch -source scripts/vivado/build_bitstream.tcl -tclargs bit $(PART) $(BUILD_DIR)

clean:
	rm -rf $(BUILD_DIR) sim_build coverage obj_dir results.xml *.vcd *.fst
	find tb -name "sim_build" -o -name "results.xml" | xargs rm -rf
