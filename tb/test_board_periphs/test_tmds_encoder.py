import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, FallingEdge


@cocotb.test()
async def test_tmds_dc_balance_and_control_tokens(dut):
    """Verify DVI 1.0 control tokens during blanking and bounded running disparity on active data."""
    cocotb.start_soon(Clock(dut.pix_clk_i, 13468, units="ps").start())

    dut.pix_rst_ni.value = 0
    dut.de_i.value = 0
    dut.ctrl_i.value = 0
    dut.data_i.value = 0
    for _ in range(4):
        await RisingEdge(dut.pix_clk_i)
    dut.pix_rst_ni.value = 1

    # Verify all 4 DVI control tokens when DE=0
    expected_tokens = {
        0b00: 0b1101010100,
        0b01: 0b0010101011,
        0b10: 0b0101010100,
        0b11: 0b1010101011,
    }
    for ctrl, tok in expected_tokens.items():
        await FallingEdge(dut.pix_clk_i)
        dut.de_i.value = 0
        dut.ctrl_i.value = ctrl
        await RisingEdge(dut.pix_clk_i)
        await FallingEdge(dut.pix_clk_i)
        assert int(dut.tmds_o.value) == tok, f"ctrl={ctrl}: expected {tok:010b}, got {int(dut.tmds_o.value):010b}"

    # Stream 256 active bytes and verify cumulative 1s vs 0s stays DC-balanced (|bias| <= 12)
    balance = 0
    for val in range(256):
        dut.de_i.value = 1
        dut.data_i.value = val
        await RisingEdge(dut.pix_clk_i)
        await FallingEdge(dut.pix_clk_i)
        sym = int(dut.tmds_o.value)
        ones = bin(sym).count("1")
        balance += ones - (10 - ones)
        assert abs(balance) <= 12, f"TMDS DC balance drifted to {balance} at val={val}"
