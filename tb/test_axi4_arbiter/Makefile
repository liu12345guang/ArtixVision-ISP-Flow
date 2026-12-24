SIM ?= verilator
TOPLEVEL_LANG ?= verilog
VERILOG_SOURCES += $(PWD)/../../rtl/pkg/artixvision_pkg.sv
VERILOG_SOURCES += $(PWD)/../../rtl/axi_arbiter/axi4_qos_arbiter.sv
TOPLEVEL = axi4_qos_arbiter
MODULE = test_axi4_arbiter
EXTRA_ARGS += --timing --sv -Wall
ifeq ($(COVERAGE),1)
EXTRA_ARGS += --coverage
endif
include $(shell cocotb-config --makefiles)/Makefile.sim
