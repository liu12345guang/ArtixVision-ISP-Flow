SIM ?= verilator
TOPLEVEL_LANG ?= verilog
VERILOG_SOURCES += $(PWD)/../../rtl/isp/isp_line_buffer.sv
VERILOG_SOURCES += $(PWD)/../../rtl/isp/isp_demosaic_bayer.sv
VERILOG_SOURCES += $(PWD)/../../rtl/isp/isp_awb_ae_gamma.sv
VERILOG_SOURCES += $(PWD)/../../rtl/isp/isp_gauss3x3.sv
VERILOG_SOURCES += $(PWD)/../../rtl/isp/isp_pipeline_top.sv
TOPLEVEL = isp_pipeline_top
MODULE = test_isp_pipeline
EXTRA_ARGS += --timing --sv -Wall -GIMG_W=64
ifeq ($(COVERAGE),1)
EXTRA_ARGS += --coverage
endif
include $(shell cocotb-config --makefiles)/Makefile.sim
