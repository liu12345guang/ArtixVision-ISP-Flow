import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly


@cocotb.test()
async def test_skid_buffer_random_backpressure(dut):
    """Verify zero data loss and strict ordering under random upstream/downstream stalls."""
    cocotb.start_soon(Clock(dut.clk_i, 10, units="ns").start())

    dut.rst_ni.value = 0
    dut.s_valid_i.value = 0
    dut.s_data_i.value = 0
    dut.m_ready_i.value = 0
    for _ in range(4):
        await RisingEdge(dut.clk_i)
    dut.rst_ni.value = 1

    sent = []
    rcvd = []
    total = 200
    idx = 0

    while len(rcvd) < total:
        # Drive upstream & downstream randomly
        if idx < total and random.random() < 0.7:
            dut.s_valid_i.value = 1
            dut.s_data_i.value = 0xBEEF0000 | idx
        else:
            dut.s_valid_i.value = 0

        dut.m_ready_i.value = 1 if random.random() < 0.6 else 0

        await ReadOnly()
        s_fire = int(dut.s_valid_i.value) and int(dut.s_ready_o.value)
        m_fire = int(dut.m_valid_o.value) and int(dut.m_ready_i.value)
        if s_fire:
            sent.append(int(dut.s_data_i.value))
            idx += 1
        if m_fire:
            rcvd.append(int(dut.m_data_o.value))

        await RisingEdge(dut.clk_i)

    assert rcvd == sent, f"Skid buffer mismatch: sent {len(sent)} vs rcvd {len(rcvd)}"
