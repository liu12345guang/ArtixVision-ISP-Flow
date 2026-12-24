import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly


@cocotb.test()
async def test_axilite_decoupled_aw_w_and_wstrb(dut):
    """Verify AXI4-Lite slave handles W-before-AW arrival, byte WSTRB, and RO version read."""
    cocotb.start_soon(Clock(dut.clk_i, 10, units="ns").start())

    dut.rst_ni.value = 0
    dut.s_axil_awaddr_i.value = 0
    dut.s_axil_awvalid_i.value = 0
    dut.s_axil_wdata_i.value = 0
    dut.s_axil_wstrb_i.value = 0
    dut.s_axil_wvalid_i.value = 0
    dut.s_axil_bready_i.value = 0
    dut.s_axil_araddr_i.value = 0
    dut.s_axil_arvalid_i.value = 0
    dut.s_axil_rready_i.value = 0
    dut.ddr_cal_done_i.value = 1
    dut.hdmi_locked_i.value = 1
    dut.active_fb_i.value = 2
    dut.ae_luma_mean_i.value = 120
    dut.frame_cnt_i.value = 42
    dut.flow_motion_cnt_i.value = 251
    dut.flow_max_mag_i.value = 208
    dut.arb_hdmi_urgent_cnt_i.value = 3
    dut.arb_total_burst_cnt_i.value = 100

    for _ in range(4):
        await RisingEdge(dut.clk_i)
    dut.rst_ni.value = 1
    await RisingEdge(dut.clk_i)

    # 1. Read HW_VERSION_ID (0x00) -> 0xA7350100
    dut.s_axil_araddr_i.value = 0x00
    dut.s_axil_arvalid_i.value = 1
    dut.s_axil_rready_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.s_axil_arvalid_i.value = 0
    await ReadOnly()
    assert int(dut.s_axil_rvalid_o.value) == 1
    assert int(dut.s_axil_rdata_o.value) == 0xA7350100
    await RisingEdge(dut.clk_i)
    dut.s_axil_rready_i.value = 0

    # 2. Send W channel 2 cycles BEFORE AW channel (decoupled ordering stress test)
    dut.s_axil_wdata_i.value = 0x90_00_80_A5
    dut.s_axil_wstrb_i.value = 0b1001  # Update only B_gain[31:24] and R_gain[7:0]
    dut.s_axil_wvalid_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.s_axil_wvalid_i.value = 0
    await RisingEdge(dut.clk_i)

    dut.s_axil_awaddr_i.value = 0x08  # REG_ISP_AWB_GAIN
    dut.s_axil_awvalid_i.value = 1
    dut.s_axil_bready_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.s_axil_awvalid_i.value = 0
    await ReadOnly()
    assert int(dut.s_axil_bvalid_o.value) == 1
    assert int(dut.awb_r_gain_o.value) == 0xA5
    assert int(dut.awb_g_gain_o.value) == 0x80  # Preserved via WSTRB[1]=0
    assert int(dut.awb_b_gain_o.value) == 0x90
