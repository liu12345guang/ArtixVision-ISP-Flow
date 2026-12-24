import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge


@cocotb.test()
async def test_hdmi_urgent_preemption_and_rr(dut):
    """Verify HDMI urgent QoS preempts CV/UDP and RR prevents starvation."""
    cocotb.start_soon(Clock(dut.clk_i, 10, units="ns").start())

    dut.rst_ni.value = 0
    dut.hdmi_urgent_i.value = 0
    dut.m0_awvalid_i.value = 0
    dut.m0_wvalid_i.value = 0
    dut.m0_bready_i.value = 1
    dut.rd_arvalid_i.value = 0
    dut.rd_rready_i.value = 0b111
    dut.s_awready_i.value = 1
    dut.s_wready_i.value = 1
    dut.s_bvalid_i.value = 0
    dut.s_arready_i.value = 1
    dut.s_rvalid_i.value = 0
    dut.s_rlast_i.value = 0
    dut.s_rdata_i.value = 0
    dut.s_rresp_i.value = 0

    for _ in range(4):
        await RisingEdge(dut.clk_i)
    dut.rst_ni.value = 1

    # 1. All 3 read masters request simultaneously with hdmi_urgent=1 -> M2 (idx 1) must win
    dut.hdmi_urgent_i.value = 1
    dut.rd_arvalid_i.value = 0b111
    await RisingEdge(dut.clk_i)
    await RisingEdge(dut.clk_i)
    assert int(dut.s_arid_o.value) == 2, f"Expected HDMI M2 (ID=2), got {int(dut.s_arid_o.value)}"
    assert int(dut.hdmi_urgent_cnt_o.value) == 1

    # Complete single-beat read response
    dut.s_rvalid_i.value = 1
    dut.s_rlast_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.s_rvalid_i.value = 0
    dut.s_rlast_i.value = 0

    # 2. Deassert urgent -> Round-Robin must advance to M3 (ID=3)
    dut.hdmi_urgent_i.value = 0
    await RisingEdge(dut.clk_i)
    await RisingEdge(dut.clk_i)
    assert int(dut.s_arid_o.value) == 3, f"Expected RR next M3 (ID=3), got {int(dut.s_arid_o.value)}"
