#!/usr/bin/env python3
"""
Unified Python cocotb + Verilator Regression Runner for ArtixVision-ISP-Flow.
Runs all 8 RTL verification suites with strict Verilator compilation and XML
failure checking.
"""

import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from cocotb.runner import get_runner

ROOT = Path(__file__).resolve().parents[1]
RTL = ROOT / "rtl"

SUITES = [
    {
        "name": "test_async_fifo",
        "sources": [RTL / "common/async_fifo.sv"],
        "toplevel": "async_fifo",
        "module": "test_async_fifo",
        "dir": ROOT / "tb/test_async_fifo",
        "params": {},
    },
    {
        "name": "test_skid_buffer",
        "sources": [RTL / "common/skid_buffer.sv"],
        "toplevel": "skid_buffer",
        "module": "test_skid_buffer",
        "dir": ROOT / "tb/test_skid_buffer",
        "params": {},
    },
    {
        "name": "test_axilite_csr",
        "sources": [RTL / "pkg/artixvision_pkg.sv", RTL / "common/axi_lite_regfile.sv"],
        "toplevel": "axi_lite_regfile",
        "module": "test_axilite_csr",
        "dir": ROOT / "tb/test_axilite_csr",
        "params": {},
    },
    {
        "name": "test_axi4_arbiter",
        "sources": [RTL / "pkg/artixvision_pkg.sv", RTL / "axi_arbiter/axi4_qos_arbiter.sv"],
        "toplevel": "axi4_qos_arbiter",
        "module": "test_axi4_arbiter",
        "dir": ROOT / "tb/test_axi4_arbiter",
        "params": {},
    },
    {
        "name": "test_isp_pipeline",
        "sources": [
            RTL / "isp/isp_line_buffer.sv",
            RTL / "isp/isp_demosaic_bayer.sv",
            RTL / "isp/isp_awb_ae_gamma.sv",
            RTL / "isp/isp_gauss3x3.sv",
            RTL / "isp/isp_pipeline_top.sv",
        ],
        "toplevel": "isp_pipeline_top",
        "module": "test_isp_pipeline",
        "dir": ROOT / "tb/test_isp_pipeline",
        "params": {"IMG_W": 64},
    },
    {
        "name": "test_lk_flow",
        "sources": [
            RTL / "isp/isp_line_buffer.sv",
            RTL / "cv_flow/lk_optical_flow_core.sv",
        ],
        "toplevel": "lk_optical_flow_core",
        "module": "test_lk_flow",
        "dir": ROOT / "tb/test_lk_flow",
        "params": {"IMG_W": 64},
    },
    {
        "name": "test_udp_stack",
        "sources": [RTL / "pkg/artixvision_pkg.sv", RTL / "eth_udp/rgmii_udp_stack.sv"],
        "toplevel": "rgmii_udp_stack",
        "module": "test_udp_stack",
        "dir": ROOT / "tb/test_udp_stack",
        "params": {},
    },
    {
        "name": "test_tmds_encoder",
        "sources": [RTL / "board/tmds_encoder.sv"],
        "toplevel": "tmds_encoder",
        "module": "test_tmds_encoder",
        "dir": ROOT / "tb/test_board_periphs",
        "params": {},
    },
]


def main() -> int:
    runner = get_runner("verilator")
    passed = []
    failed = []

    for s in SUITES:
        print(f"\n==================== [{s['name']}] ====================")
        build_dir = s["dir"] / "sim_build"
        sys.path.insert(0, str(s["dir"]))
        try:
            runner.build(
                verilog_sources=s["sources"],
                hdl_toplevel=s["toplevel"],
                build_dir=build_dir,
                parameters=s["params"],
                build_args=[
                    "--timing",
                    "--sv",
                    "-Wno-UNUSEDSIGNAL",
                    "-Wno-UNUSEDPARAM",
                    "-Wno-PINCONNECTEMPTY",
                    "-Wno-DECLFILENAME",
                ],
                always=True,
            )
            res_xml = runner.test(
                hdl_toplevel=s["toplevel"],
                test_module=s["module"],
                build_dir=build_dir,
                test_dir=build_dir,
            )
            tree = ET.parse(res_xml)
            failures = tree.findall(".//failure")
            if failures:
                raise AssertionError(f"{len(failures)} test(s) failed in {res_xml}")
            passed.append(s["name"])
            print(f"  -> [PASS] {s['name']}")
        except Exception as exc:
            failed.append((s["name"], str(exc)))
            print(f"  -> [FAIL] {s['name']}: {exc}")
        finally:
            if str(s["dir"]) in sys.path:
                sys.path.remove(str(s["dir"]))

    print("\n================ REGRESSION SUMMARY ================")
    print(f"  Passed: {len(passed)}/{len(SUITES)} -> {passed}")
    if failed:
        print(f"  Failed: {len(failed)}/{len(SUITES)}")
        for name, err in failed:
            print(f"    - {name}: {err}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
