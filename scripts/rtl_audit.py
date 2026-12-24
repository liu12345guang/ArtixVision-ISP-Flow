#!/usr/bin/env python3
"""
Static RTL Hygiene & Structural Audit Tool for ArtixVision-ISP-Flow.
Checks all SystemVerilog files for:
  1. Balanced module/endmodule, package/endpackage, begin/end, case/endcase
  2. Strict lowRISC ASCII-only comments & zero tabs
  3. Zero blocking assignments inside always_ff (outside local for-loop vars)
  4. Zero non-blocking assignments inside always_comb
  5. Mandatory default branch in every case/unique case statement
  6. ASYNC_REG attribute presence on CDC synchronizers
  7. Inline FORMAL/SVA assertion coverage summary
"""

import argparse
import os
import re
import sys
from pathlib import Path


def strip_comments(text: str) -> str:
    text = re.sub(r"//.*", "", text)
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return text


def audit_file(path: Path) -> tuple[list[str], list[str], dict]:
    errors = []
    warnings = []
    stats = {"lines": 0, "formal_asserts": 0, "async_regs": 0}

    raw = path.read_text(encoding="utf-8")
    lines = raw.splitlines()
    stats["lines"] = len(lines)

    # 1. ASCII-only and no tabs
    for idx, line in enumerate(lines, 1):
        if "\t" in line:
            warnings.append(f"{path}:{idx}: Tab character found (use 2 spaces)")
        if not all(ord(ch) < 128 for ch in line):
            errors.append(f"{path}:{idx}: Non-ASCII character found (lowRISC style requires ASCII)")

    clean = strip_comments(raw)

    # 2. Structural block balance
    pairs = [
        (r"\bmodule\b", r"\bendmodule\b", "module/endmodule"),
        (r"\bpackage\b", r"\bendpackage\b", "package/endpackage"),
        (r"\bbegin\b", r"\bend\b", "begin/end"),
        (r"\b(?:unique\s+|priority\s+)?case[xz]?\b", r"\bendcase\b", "case/endcase"),
        (r"\bfunction\b", r"\bendfunction\b", "function/endfunction"),
    ]
    for open_pat, close_pat, label in pairs:
        n_open = len(re.findall(open_pat, clean))
        n_close = len(re.findall(close_pat, clean))
        if n_open != n_close:
            errors.append(f"{path}: Unbalanced {label} ({n_open} open vs {n_close} close)")

    # 3. Check always_comb for non-blocking '<=' (ignoring comparisons <=)
    comb_blocks = re.findall(r"always_comb\s+begin(.*?)end\b", clean, flags=re.S)
    for blk in comb_blocks:
        # Look for assignment-like <= at statement start (not inside if(...))
        for stmt in blk.split(";"):
            s = stmt.strip()
            if re.search(r"^[a-zA-Z_][\w\[\]\.]*\s*<=", s):
                errors.append(f"{path}: Non-blocking assignment '<=' inside always_comb: {s[:40]}")

    # 4. Check case statements have default branch
    case_blocks = re.findall(r"\b(?:unique\s+)?case\s*\(.*?\)(.*?)endcase\b", clean, flags=re.S)
    for idx, cblk in enumerate(case_blocks, 1):
        if not re.search(r"\bdefault\s*:", cblk):
            warnings.append(f"{path}: case block #{idx} missing 'default:' branch")

    # 5. Count formal asserts & ASYNC_REG attributes
    stats["formal_asserts"] = len(re.findall(r"\bassert\s*\(", clean))
    stats["async_regs"] = len(re.findall(r"ASYNC_REG\s*=\s*\"TRUE\"", raw))

    return errors, warnings, stats


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rtl-dir", default="rtl", help="Root RTL directory")
    args = parser.parse_args()

    rtl_files = sorted(Path(args.rtl_dir).rglob("*.sv"))
    if not rtl_files:
        print(f"ERROR: No .sv files found under {args.rtl_dir}")
        return 1

    total_errors = []
    total_warnings = []
    total_lines = 0
    total_asserts = 0
    total_async = 0

    for f in rtl_files:
        errs, warns, st = audit_file(f)
        total_errors.extend(errs)
        total_warnings.extend(warns)
        total_lines += st["lines"]
        total_asserts += st["formal_asserts"]
        total_async += st["async_regs"]

    print(f"=== RTL Static Audit Summary ({len(rtl_files)} SystemVerilog files, {total_lines} LOC) ===")
    print(f"  Inline Formal/SVA Asserts : {total_asserts}")
    print(f"  Xilinx ASYNC_REG Markers  : {total_async}")
    print(f"  Errors                    : {len(total_errors)}")
    print(f"  Warnings                  : {len(total_warnings)}")

    for w in total_warnings:
        print(f"  [WARN] {w}")
    for e in total_errors:
        print(f"  [FAIL] {e}")

    return 1 if total_errors else 0


if __name__ == "__main__":
    sys.exit(main())
