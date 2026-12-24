SIM ?= verilator
TOPLEVEL_LANG ?= verilog
VERILOG_SOURCES += $(PWD)/../../rtl/common/async_fifo.sv
TOPLEVEL = async_fifo
MODULE = test_async_fifo
EXTRA_ARGS += --timing --sv -Wall
ifeq ($(COVERAGE),1)
EXTRA_ARGS += --coverage
endif
include $(shell cocotb-config --makefiles)/Makefile.sim
