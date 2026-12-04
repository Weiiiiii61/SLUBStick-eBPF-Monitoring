#!/usr/bin/env python3
"""Collect per-run monitor data into one table.

Reads <results-dir>/runs.csv and, for every run folder, events.csv, metadata.json,
monitor.log and (ebpf_tracepoint_uprobe only) phases.csv.
Runs labelled KERNEL_ERROR, HANG or ERROR are invalid and skipped unless
--include-invalid is given.
Writes <results-dir>/monitor_runs.csv with one row per run:

  experiment, cell, rep, result, duration_s,
  kmalloc, kfree, mm_page_alloc, mm_page_free, total_events, events_per_s,
  lost_events,
  <func>_calls, <func>_total_ms   for each of the three phase functions (uprobe runs)
"""
import argparse
import json
import re
from pathlib import Path

import pandas as pd

EVENTS = ["kmalloc", "kfree", "mm_page_alloc", "mm_page_free"]
PHASES = ["alloc_objs", "timed_alloc_objs", "free_objs_and_alloc_mmap"]
LOST_RE = re.compile(r"Lost\s+(\d+)\s+events", re.I)


def phase_stats(path):
    """Sum of (EXIT - ENTER) per function, pairing events in time order."""
    out = {}
    if not path.exists():
        return out
    df = pd.read_csv(path)
    for func in PHASES:
        sub = df[df["function"] == func].sort_values("time_ns")
        enters = sub[sub["event"] == "ENTER"]["time_ns"].tolist()
        exits = sub[sub["event"] == "EXIT"]["time_ns"].tolist()
        n = min(len(enters), len(exits))
        out[f"{func}_calls"] = n
        out[f"{func}_total_ms"] = sum(e - s for s, e in zip(enters[:n], exits[:n])) / 1e6
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("results_dir", type=Path)
    ap.add_argument("--include-invalid", action="store_true",
                    help="also include KERNEL_ERROR / HANG / ERROR runs")
    args = ap.parse_args()

    runs = pd.read_csv(args.results_dir / "runs.csv")
    if not args.include_invalid:
        runs = runs[~runs["result"].isin(["KERNEL_ERROR", "HANG", "ERROR"])]
    rows = []
    for r in runs.itertuples():
        d = args.results_dir / str(r.run_dir)
        if not d.is_dir():
            continue
        row = {"experiment": r.experiment, "cell": r.cell, "rep": r.rep, "result": r.result}
        meta = json.loads((d / "metadata.json").read_text()) if (d / "metadata.json").exists() else {}
        row["duration_s"] = meta.get("duration_s")
        counts = {e: 0 for e in EVENTS}
        if (d / "events.csv").exists():
            ev = pd.read_csv(d / "events.csv")
            counts.update(dict(zip(ev["event"], ev["count"])))
        row.update(counts)
        row["total_events"] = sum(counts.values())
        dur = row["duration_s"]
        row["events_per_s"] = row["total_events"] / dur if dur else None
        log = d / "monitor.log"
        row["lost_events"] = sum(int(m) for m in LOST_RE.findall(log.read_text(errors="ignore"))) if log.exists() else None
        row.update(phase_stats(d / "phases.csv"))
        rows.append(row)

    out = pd.DataFrame(rows)
    path = args.results_dir / "monitor_runs.csv"
    out.to_csv(path, index=False)
    print(f"{len(out)} runs -> {path}")


if __name__ == "__main__":
    main()
