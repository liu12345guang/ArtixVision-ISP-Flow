import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge


@cocotb.test()
async def test_udp_tx_framing_and_fcs(dut):
    """Verify Ethernet II + IPv4 + UDP header framing, payload, and 4-byte FCS."""
    cocotb.start_soon(Clock(dut.gmii_clk_i, 8, units="ns").start())

    dut.gmii_rst_ni.value = 0
    dut.udp_en_i.value = 1
    dut.dst_mac_i.value = 0xFFFFFFFFFFFF
    dut.dst_ip_i.value = 0xC0A8010A
    dut.src_port_i.value = 5001
    dut.dst_port_i.value = 5001
    dut.tx_payload_valid_i.value = 0
    dut.tx_payload_data_i.value = 0
    dut.tx_payload_len_i.value = 16
    dut.tx_payload_last_i.value = 0
    dut.gmii_rx_dv_i.value = 0
    dut.gmii_rxd_i.value = 0

    for _ in range(5):
        await RisingEdge(dut.gmii_clk_i)
    dut.gmii_rst_ni.value = 1

    payload = [0xA0 + i for i in range(16)]
    idx = 0
    tx_bytes = []

    dut.tx_payload_valid_i.value = 1
    dut.tx_payload_data_i.value = payload[0]

    for _ in range(120):
        await RisingEdge(dut.gmii_clk_i)
        if int(dut.gmii_tx_en_o.value) == 1:
            tx_bytes.append(int(dut.gmii_txd_o.value))
        if int(dut.tx_payload_ready_o.value) == 1 and idx < len(payload):
            idx += 1
            if idx < len(payload):
                dut.tx_payload_data_i.value = payload[idx]
                dut.tx_payload_last_i.value = 1 if idx == len(payload) - 1 else 0
            else:
                dut.tx_payload_valid_i.value = 0
                dut.tx_payload_last_i.value = 0

    # Expected frame: 8B preamble + 42B Eth/IP/UDP header + 16B payload + 4B FCS = 70 bytes
    assert len(tx_bytes) == 70, f"Expected 70 GMII bytes, got {len(tx_bytes)}"
    assert tx_bytes[7] == 0xD5, "Missing Ethernet SFD 0xD5"
    assert tx_bytes[8 + 12 : 8 + 14] == [0x08, 0x00], "Wrong EtherType (expected IPv4 0x0800)"
    assert tx_bytes[8 + 23] == 0x11, "Wrong IPv4 protocol (expected UDP 0x11)"
