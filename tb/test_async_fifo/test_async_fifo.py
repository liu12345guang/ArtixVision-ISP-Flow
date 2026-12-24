import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly, Timer


@cocotb.test()
async def test_async_fifo_randomized_cdc(dut):
    """Randomized dual-clock stress test (74.25 MHz write vs 100 MHz read)."""
    cocotb.start_soon(Clock(dut.wr_clk_i, 13468, units="ps").start())
    cocotb.start_soon(Clock(dut.rd_clk_i, 10000, units="ps").start())

    dut.wr_rst_ni.value = 0
    dut.rd_rst_ni.value = 0
    dut.wr_en_i.value = 0
    dut.rd_en_i.value = 0
    dut.wr_data_i.value = 0
    await Timer(50, units="ns")
    dut.wr_rst_ni.value = 1
    dut.rd_rst_ni.value = 1

    expected = []
    received = []
    num_items = 256

    async def writer():
        for i in range(num_items):
            val = (i * 0x01010101) & 0xFFFFFFFF
            while True:
                await RisingEdge(dut.wr_clk_i)
                if int(dut.wr_full_o.value) == 0 and random.random() < 0.7:
                    dut.wr_en_i.value = 1
                    dut.wr_data_i.value = val
                    expected.append(val)
                    break
                else:
                    dut.wr_en_i.value = 0
        await RisingEdge(dut.wr_clk_i)
        dut.wr_en_i.value = 0

    async def reader():
        while len(received) < num_items:
            await RisingEdge(dut.rd_clk_i)
            if int(dut.rd_empty_o.value) == 0 and random.random() < 0.65:
                dut.rd_en_i.value = 1
                await RisingEdge(dut.rd_clk_i)
                dut.rd_en_i.value = 0
                # Wait for NBA update of registered rd_data_o to settle
                await ReadOnly()
                received.append(int(dut.rd_data_o.value))
            else:
                dut.rd_en_i.value = 0

    w_task = cocotb.start_soon(writer())
    r_task = cocotb.start_soon(reader())
    await w_task
    await r_task

    assert received == expected, f"CDC mismatch: first diff at {[i for i,(a,b) in enumerate(zip(received,expected)) if a!=b][:5]}"
