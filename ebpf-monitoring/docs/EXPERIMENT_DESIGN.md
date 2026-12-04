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

### Run order
All PUD cells run before any PMD cell, on every boot. Experiments 2 and 3 therefore are
not run one after the other; `run_all.sh` runs the PUD cells of both first, then the PMD
cells of both (experiments 2 and 3 can run only one part with `E6_PART=pud|pmd`). PUD attack
runs after PMD attack runs on the same boot break the kernel (see `KNOWN_ISSUES.md`); the
runner refuses to start a PUD cell once a PMD run has started since boot.

## Result labels
Each E6 run is labelled from the workload output using the same strings as the official
`eval.py`: `SUCCESS`, `FAIL`, `RETRY`. `RETRY` (the timing side channel found no usable
start) is reported separately and is not counted as a failure. Other valid labels:
`TIMEOUT` (the workload exceeded `RUN_TIMEOUT` and was killed) and `UNKNOWN` (exit 0 but no
label). Control runs are `OK`. Success rate is `SUCCESS / (SUCCESS + FAIL)`, as in `eval.py`.

Invalid runs are recorded but never counted as a completed repetition; the same repetition
is redone when the experiment is resumed:

| Label | Meaning | What the runner does |
|---|---|---|
| `KERNEL_ERROR` | new `BUG` / `Oops` / `WARNING` / lockup lines in `dmesg` since the run started, or a new D/W/L taint flag | saves an incident, stops the batch |
| `HANG` | the run did not finish within `RUN_HARD_TIMEOUT`, or a process survived `SIGKILL` | saves an incident, stops the batch |
| `ERROR` | monitor or tool failure (non-zero exit without a label) | redoes the run; stops after `MAX_CONSECUTIVE_ERRORS` in a row |

Rationale: SLUBStick deliberately corrupts slab state, and a failed attempt can occasionally
break the kernel (this also happened once in the plain, unmonitored E6 runs). Once the kernel
has oopsed, every later run is invalid, so the batch must stop and the VM must be rebooted.

## Comparability rules
- Use the official evaluation environment and its official parameters; the scripts never
  change system settings (Huge Pages, CPU pinning setup, etc.).
- All parameters live in `experiments/config.sh`; nothing is hard-coded elsewhere.
- Every run is recorded in `runs.csv`; an `environment_snapshot.txt` (kernel, bpftrace
  version, memory, CPU count, config) is written at the start of each results directory.
- Never run on a kernel that has already oopsed or warned since boot; the runner refuses to
  start in that case (`ALLOW_TAINTED=1` overrides it, but the results are then suspect).
- Interpret event counts carefully: many allocation events do not by themselves mean
  the cross-cache attack succeeded.
