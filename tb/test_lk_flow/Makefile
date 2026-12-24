SIM ?= verilator
TOPLEVEL_LANG ?= verilog
VERILOG_SOURCES += $(PWD)/../../rtl/isp/isp_line_buffer.sv
VERILOG_SOURCES += $(PWD)/../../rtl/cv_flow/lk_optical_flow_core.sv
TOPLEVEL = lk_optical_flow_core
MODULE = test_lk_flow
EXTRA_ARGS += --timing --sv -Wall -GIMG_W=64
ifeq ($(COVERAGE),1)
EXTRA_ARGS += --coverage
endif
include $(shell cocotb-config --makefiles)/Makefile.sim
