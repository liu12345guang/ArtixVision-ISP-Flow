SIM ?= verilator
TOPLEVEL_LANG ?= verilog
VERILOG_SOURCES += $(PWD)/../../rtl/pkg/artixvision_pkg.sv
VERILOG_SOURCES += $(PWD)/../../rtl/eth_udp/rgmii_udp_stack.sv
TOPLEVEL = rgmii_udp_stack
MODULE = test_udp_stack
EXTRA_ARGS += --timing --sv -Wall
ifeq ($(COVERAGE),1)
EXTRA_ARGS += --coverage
endif
include $(shell cocotb-config --makefiles)/Makefile.sim
