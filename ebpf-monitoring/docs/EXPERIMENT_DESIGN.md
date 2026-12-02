# Experiment design

## Goal
Characterise the kernel memory-allocator activity (kmalloc / kfree / page alloc / page free)
that accompanies the SLUBStick cross-cache attack, using eBPF, and compare it with
control workloads. The exploit itself is never modified; monitoring is VM-wide.

## Monitors
- **`ebpf_tracepoint`**: attaches to the four `kmem` tracepoints only.
- **`ebpf_tracepoint_uprobe`**: the same four tracepoints, plus a uprobe/uretprobe pair on
  each of `alloc_objs`, `timed_alloc_objs`, `free_objs_and_alloc_mmap` in the attack binary.
  This yields the timestamps of each userspace phase (`phases.csv`) next to the kernel events.

Both run in `detailed` mode: per-event-type counters, 100 ms time bins, and `kmalloc`
requested/allocated size histograms. Each run starts its own bpftrace session, waits for
`MONITOR_READY`, runs the workload, then stops the session and writes the files.

## Experiments
1. **Controls (C0-C3)**, monitored with `ebpf_tracepoint`, 30 runs each:
   - C0 idle (`sleep`), C1 CPU stress, C2 memory stress, C3 socket stress (`stress-ng`).
   - Commands are defined in `experiments/config.sh`.
2. **E6 + `ebpf_tracepoint`**: the official E6 matrix, every run wrapped by the monitor.
3. **E6 + `ebpf_tracepoint_uprobe`**: the same matrix with the uprobe monitor.

### E6 matrix (identical to the official `do_eval.sh`)
| Type | Object sizes | Pinning | Runs per cell | Cells |
|---|---|---|---|---|
| PUD | 8, 16, 32, 64, 96, 128, 256 | with | 1024 | 7 |
| PUD | same | without (extra argument `0`) | 1024 | 7 |
| PMD | 512, 1024, 2048, 4096 | with | 128 | 4 |
| PMD | same | without | 128 | 4 |

Total: 22 cells, 15,360 runs per experiment.

## Result labels
Each E6 run is labelled from the workload output using the same strings as the official
`eval.py`: `SUCCESS`, `FAIL`, `RETRY`. `RETRY` (the timing side channel found no usable
start) is reported separately and is not counted as a failure. Other labels: `TIMEOUT`,
`ERROR` (non-zero exit without a label), `UNKNOWN`. Control runs are `OK` or `ERROR`.
Success rate is `SUCCESS / (SUCCESS + FAIL)`, as in `eval.py`.

## Comparability rules
- Use the official evaluation environment and its official parameters; the scripts never
  change system settings (Huge Pages, CPU pinning setup, etc.).
- All parameters live in `experiments/config.sh`; nothing is hard-coded elsewhere.
- Every run is recorded in `runs.csv`; an `environment_snapshot.txt` (kernel, bpftrace
  version, memory, CPU count, config) is written at the start of each results directory.
- Interpret event counts carefully: many allocation events do not by themselves mean
  the cross-cache attack succeeded.
