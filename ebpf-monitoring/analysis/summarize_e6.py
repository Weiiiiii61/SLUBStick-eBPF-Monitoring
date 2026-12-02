#!/usr/bin/env python3
"""Tally SUCCESS / FAIL / RETRY per E6 cell for the monitored experiments.

Reads <results-dir>/runs.csv (written by experiments/*.sh) and writes
<results-dir>/summary_e6.csv with one row per (experiment, cell).
success_rate follows the official eval.py definition: SUCCESS / (SUCCESS + FAIL);
RETRY is counted separately and is NOT treated as a failure.
"""
import argparse
import re
from pathlib import Path

import pandas as pd


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("results_dir", type=Path)
    args = ap.parse_args()

    runs = pd.read_csv(args.results_dir / "runs.csv")
    e6 = runs[runs["experiment"].str.startswith("ebpf_")].copy()
    if e6.empty:
        raise SystemExit("no E6 runs found in runs.csv")

    parts = e6["cell"].str.extract(r"^(pud|pmd)_(\d+)_(pin|nopin)$")
    e6["type"], e6["obj_size"], e6["pinning"] = parts[0], parts[1].astype(int), parts[2]

    table = (
        e6.groupby(["experiment", "type", "obj_size", "pinning", "result"])
        .size()
        .unstack("result", fill_value=0)
        .reset_index()
    )
    for col in ("SUCCESS", "FAIL", "RETRY", "TIMEOUT", "ERROR", "UNKNOWN"):
        if col not in table:
            table[col] = 0
    table["runs"] = table[["SUCCESS", "FAIL", "RETRY", "TIMEOUT", "ERROR", "UNKNOWN"]].sum(axis=1)
    denom = (table["SUCCESS"] + table["FAIL"]).replace(0, float("nan"))
    table["success_rate_pct"] = (100 * table["SUCCESS"] / denom).round(1)
    table = table.sort_values(["experiment", "type", "pinning", "obj_size"])
    cols = ["experiment", "type", "pinning", "obj_size", "runs", "SUCCESS", "FAIL", "RETRY",
            "TIMEOUT", "ERROR", "UNKNOWN", "success_rate_pct"]
    out = args.results_dir / "summary_e6.csv"
    table[cols].to_csv(out, index=False)
    print(table[cols].to_string(index=False))
    print(f"\nwritten: {out}")


if __name__ == "__main__":
    main()
