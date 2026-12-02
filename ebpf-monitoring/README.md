# eBPF monitoring of SLUBStick

This folder adds an eBPF-based observation of the SLUBStick exploit's kernel memory activity,
without modifying the exploit. Everything outside this folder is the original SLUBStick code.

## What is measured

Each experiment runs a workload while a bpftrace-based monitor records the kernel events
`kmem:kmalloc`, `kmem:kfree`, `kmem:mm_page_alloc`, `kmem:mm_page_free`
(per-run totals, 100 ms time bins, and request/allocation size histograms).

| # | Experiment | Workload | Monitor | Repetitions |
|---|---|---|---|---|
| 1 | `controls` | C0 idle, C1 CPU stress, C2 memory stress, C3 socket stress | `ebpf_tracepoint` | 30 per control |
| 2 | `ebpf_tracepoint` | official E6 (PUD + PMD, with/without CPU pinning, all object sizes) | `ebpf_tracepoint` | as in the official `do_eval.sh` |
| 3 | `ebpf_tracepoint_uprobe` | same E6 workload | `ebpf_tracepoint` **plus** uprobes on `alloc_objs`, `timed_alloc_objs`, `free_objs_and_alloc_mmap` | as in the official `do_eval.sh` |

## Layout

```
ebpf-monitoring/
  docs/          design, setup, hand-off runbook, monitor output formats, known issues
  monitors/      ebpf_tracepoint.py, ebpf_tracepoint_uprobe.py (+ legacy/ early bpftrace scripts)
  experiments/   config.sh, one script per experiment, run_all.sh wrapper
  analysis/      summarize_e6.py, summarize_monitor.py, compare.py
  tools/         check_env.sh (pre-flight checks)
  results/       output conventions (raw data is not committed)
```

## Quick start

Inside the (official) evaluation VM, as a normal user with sudo:

```bash
git clone <this repository> && cd SLUBStick-eBPF-Monitoring/ebpf-monitoring/experiments
./run_all.sh --dry-run          # show what would run
./run_all.sh --reps 3           # smoke test: 3 runs per cell
./run_all.sh                    # full run (resumable)
```

Then, on any machine with Python 3 (`pip install -r analysis/requirements.txt`):

```bash
python3 analysis/summarize_e6.py      <results-dir>
python3 analysis/summarize_monitor.py <results-dir>
python3 analysis/compare.py           <results-dir>
```

See [`docs/HANDOFF.md`](docs/HANDOFF.md) for the full step-by-step runbook.
