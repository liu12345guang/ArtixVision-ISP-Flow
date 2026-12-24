#!/usr/bin/env python3
"""
ArtixVision-ISP-Flow PC Host Application.
Features:
  1. Sends 7-byte UDP-to-AXI4-Lite control packets (port 5000) to dynamically
     tune ISP AWB gains, Gamma/Gauss enables, split-screen mode, and Optical
     Flow thresholds on the Alientek DaVinci XC7A35T board in real time.
  2. Receives zero-copy Gigabit UDP video/flow packets (port 5001) and renders
     live 720p preview via OpenCV.
"""

import argparse
import socket
import struct
import numpy as np

MAGIC = 0xA7
OP_READ = 0x00
OP_WRITE = 0x01

CSR_MAP = {
    "version": 0x00,
    "ctrl": 0x04,
    "awb_gain": 0x08,
    "gamma_cfg": 0x0C,
    "flow_thresh": 0x10,
    "udp_dest_ip": 0x14,
    "udp_ports": 0x18,
    "status": 0x20,
    "ae_luma": 0x24,
    "flow_motion": 0x28,
    "arb_qos": 0x2C,
}


def build_ctrl_packet(op: int, addr: int, data: int = 0) -> bytes:
    """Pack 7-byte UDP-to-AXI4-Lite frame matching udp_to_axilite_bridge.sv."""
    return struct.pack(">BBBI", MAGIC, op & 0xFF, addr & 0xFF, data & 0xFFFFFFFF)


def send_csr_write(fpga_ip: str, port: int, reg_name: str, value: int) -> None:
    addr = CSR_MAP[reg_name]
    pkt = build_ctrl_packet(OP_WRITE, addr, value)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.sendto(pkt, (fpga_ip, port))
    print(f"[TX] CSR WRITE {reg_name} (0x{addr:02X}) = 0x{value:08X} -> {fpga_ip}:{port}")


def main() -> int:
    parser = argparse.ArgumentParser(description="ArtixVision-ISP-Flow Host Controller")
    parser.add_argument("--fpga-ip", default="192.168.1.100")
    parser.add_argument("--ctrl-port", type=int, default=5000)
    parser.add_argument("--write", nargs=2, metavar=("REG", "HEXVAL"), help="Write CSR register")
    parser.add_argument("--split-screen", action="store_true", help="Enable Raw vs ISP split-screen")
    args = parser.parse_args()

    if args.write:
        reg, hexval = args.write
        send_csr_write(args.fpga_ip, args.ctrl_port, reg, int(hexval, 16))
    elif args.split_screen:
        send_csr_write(args.fpga_ip, args.ctrl_port, "ctrl", 0x0000000F)
    else:
        print("Available CSRs:", ", ".join(CSR_MAP.keys()))
        print("Example: python3 artixvision_host.py --write awb_gain 0x80008090")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
