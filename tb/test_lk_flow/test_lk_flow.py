from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge


@cocotb.test()
async def test_lk_flow_motion_detection(dut):
    """Feed 64x64 moving-object golden grayscale pairs and verify non-zero motion detection."""
    cocotb.start_soon(Clock(dut.clk_i, 10, units="ns").start())

    dut.rst_ni.value = 0
    dut.frame_start_i.value = 0
    dut.flow_en_i.value = 1
    dut.det_min_thresh_i.value = 1024
    dut.mag_thresh_i.value = 16
    dut.pix_valid_i.value = 0
    dut.curr_gray_i.value = 0
    dut.prev_gray_i.value = 0

    for _ in range(5):
        await RisingEdge(dut.clk_i)
    dut.rst_ni.value = 1

    vec_dir = Path(__file__).resolve().parents[2] / "sim" / "vectors"
    g0 = [int(x, 16) for x in (vec_dir / "gray0_64x64.hex").read_text().splitlines() if x.strip()]
    g1 = [int(x, 16) for x in (vec_dir / "gray1_64x64.hex").read_text().splitlines() if x.strip()]

    dut.frame_start_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.frame_start_i.value = 0

    motion_hits = 0
    for c_px, p_px in zip(g1, g0):
        dut.pix_valid_i.value = 1
        dut.curr_gray_i.value = c_px
        dut.prev_gray_i.value = p_px
        await RisingEdge(dut.clk_i)
        if int(dut.motion_flag_o.value) == 1:
            motion_hits += 1

    dut.pix_valid_i.value = 0
    for _ in range(16):
        await RisingEdge(dut.clk_i)
        if int(dut.motion_flag_o.value) == 1:
            motion_hits += 1

    assert motion_hits > 0, "Expected non-zero motion pixels on moving-object test vector"
