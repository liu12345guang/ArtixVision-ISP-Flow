from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge


@cocotb.test()
async def test_isp_64x64_streaming(dut):
    """Stream 64x64 golden Bayer vectors through isp_pipeline_top and verify output validity."""
    cocotb.start_soon(Clock(dut.clk_i, 13468, units="ps").start())

    dut.rst_ni.value = 0
    dut.frame_start_i.value = 0
    dut.isp_en_i.value = 1
    dut.split_screen_i.value = 0
    dut.awb_r_gain_i.value = 128
    dut.awb_g_gain_i.value = 128
    dut.awb_b_gain_i.value = 128
    dut.gamma_en_i.value = 1
    dut.gauss_en_i.value = 1
    dut.raw_valid_i.value = 0
    dut.raw_data_i.value = 0

    for _ in range(5):
        await RisingEdge(dut.clk_i)
    dut.rst_ni.value = 1

    vec_path = Path(__file__).resolve().parents[2] / "sim" / "vectors" / "bayer0_64x64.hex"
    pixels = [int(line.strip(), 16) for line in vec_path.read_text().splitlines() if line.strip()]

    dut.frame_start_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.frame_start_i.value = 0

    valid_out_cnt = 0
    for px in pixels:
        dut.raw_valid_i.value = 1
        dut.raw_data_i.value = px
        await RisingEdge(dut.clk_i)
        if int(dut.rgb565_valid_o.value) == 1:
            valid_out_cnt += 1

    dut.raw_valid_i.value = 0
    for _ in range(16):
        await RisingEdge(dut.clk_i)
        if int(dut.rgb565_valid_o.value) == 1:
            valid_out_cnt += 1

    assert valid_out_cnt == len(pixels), f"Expected {len(pixels)} pixels, got {valid_out_cnt}"
