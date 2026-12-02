#!/usr/bin/env python3
"""Make the report figures from monitor_runs.csv (our own experiments only).

  fig_controls_rates.png     events/s of kmalloc, kfree, mm_page_alloc, mm_page_free for C0-C3
  fig_tracepoint_vs_uprobe.png  total events per run, ebpf_tracepoint vs ebpf_tracepoint_uprobe, per cell
  fig_phase_times.png        time spent in each userspace phase (uprobe runs)
  compare_tables.csv         the numbers behind the figures (mean, median, std per group)
"""
import argparse
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

EVENTS = ["kmalloc", "kfree", "mm_page_alloc", "mm_page_free"]
PHASES = ["alloc_objs", "timed_alloc_objs", "free_objs_and_alloc_mmap"]


def stats(df, by, cols):
    g = df.groupby(by)[cols].agg(["count", "mean", "median", "std"])
    g.columns = ["_".join(c) for c in g.columns]
    return g.reset_index()


def fig_controls(df, out):
    c = df[df["experiment"] == "controls"].copy()
    if c.empty:
        return None
    for e in EVENTS:
        c[e + "_per_s"] = c[e] / c["duration_s"]
    fig, axes = plt.subplots(1, 4, figsize=(14, 3.6))
    cells = sorted(c["cell"].unique())
    for ax, e in zip(axes, EVENTS):
        ax.boxplot([c[c["cell"] == k][e + "_per_s"].dropna() for k in cells])
        ax.set_xticklabels([k.split("_")[0] for k in cells])
        ax.set_title(e)
        ax.set_ylabel("events / s")
    fig.tight_layout()
    fig.savefig(out / "fig_controls_rates.png", dpi=150)
    return stats(c, "cell", [e + "_per_s" for e in EVENTS]).assign(table="controls")


def fig_tp_vs_up(df, out):
    e6 = df[df["experiment"].isin(["ebpf_tracepoint", "ebpf_tracepoint_uprobe"])]
    if e6.empty or e6["experiment"].nunique() < 2:
        return None
    cells = sorted(e6["cell"].unique())
    fig, ax = plt.subplots(figsize=(max(8, len(cells) * 0.6), 4))
    width = 0.38
    for i, (exp, color) in enumerate([("ebpf_tracepoint", "#4C78A8"), ("ebpf_tracepoint_uprobe", "#F58518")]):
        means = [e6[(e6["experiment"] == exp) & (e6["cell"] == k)]["total_events"].mean() for k in cells]
        ax.bar([x + (i - 0.5) * width for x in range(len(cells))], means, width, label=exp, color=color)
    ax.set_xticks(range(len(cells)))
    ax.set_xticklabels(cells, rotation=70, ha="right", fontsize=7)
    ax.set_ylabel("mean total kmem events per run")
    ax.legend()
    fig.tight_layout()
    fig.savefig(out / "fig_tracepoint_vs_uprobe.png", dpi=150)
    return stats(e6, ["experiment", "cell"], ["total_events", "duration_s"]).assign(table="tracepoint_vs_uprobe")


def fig_phases(df, out):
    u = df[df["experiment"] == "ebpf_tracepoint_uprobe"]
    cols = [f"{p}_total_ms" for p in PHASES]
    if u.empty or not set(cols) <= set(u.columns):
        return None
    cells = sorted(u["cell"].unique())
    fig, ax = plt.subplots(figsize=(max(8, len(cells) * 0.6), 4))
    bottom = [0.0] * len(cells)
    for col in cols:
        vals = [u[u["cell"] == k][col].mean() for k in cells]
        ax.bar(range(len(cells)), vals, bottom=bottom, label=col.replace("_total_ms", ""))
        bottom = [b + (v if v == v else 0) for b, v in zip(bottom, vals)]
    ax.set_xticks(range(len(cells)))
    ax.set_xticklabels(cells, rotation=70, ha="right", fontsize=7)
    ax.set_ylabel("mean time in phase (ms)")
    ax.legend(fontsize=7)
    fig.tight_layout()
    fig.savefig(out / "fig_phase_times.png", dpi=150)
    return stats(u, "cell", cols).assign(table="phases")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("results_dir", type=Path)
    ap.add_argument("--out", type=Path, default=None, help="figure directory (default: <results_dir>/figures)")
    args = ap.parse_args()
    out = args.out or args.results_dir / "figures"
    out.mkdir(parents=True, exist_ok=True)

    df = pd.read_csv(args.results_dir / "monitor_runs.csv")
    tables = [t for t in (fig_controls(df, out), fig_tp_vs_up(df, out), fig_phases(df, out)) if t is not None]
    if tables:
        pd.concat(tables, ignore_index=True).to_csv(out / "compare_tables.csv", index=False)
    print(f"figures and tables in {out}")


if __name__ == "__main__":
    main()
