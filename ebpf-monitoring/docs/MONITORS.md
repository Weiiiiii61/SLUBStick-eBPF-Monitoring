# Monitors and output formats

Both monitors are invoked as
```bash
sudo python3 monitors/<monitor>.py --mode detailed [--timeout SEC] --output-dir DIR -- <command...>
```
(`ebpf_tracepoint_uprobe.py` additionally takes `--target-binary /abs/path/to/eval_*.elf`).
Use absolute paths for the workload: it is started with the invoking user's home directory
as working directory.

## Files written per run (`DIR/e3_<UTC timestamp>/`)
| File | Content |
|---|---|
| `events.csv` | `event,count` - total count of each kmem event during the run |
| `time_bins.csv` | `event,bin_id,time_bin_ns,count` - counts per 100 ms bin (`nsecs / 100000000`) |
| `histograms.csv` | `metric,bucket,count` - power-of-two histograms of `kmalloc` requested and allocated bytes |
| `metadata.json` | run id, kernel, mode, command, start/end time, `duration_s`, return codes, `timed_out`, error, counts |
| `workload.log` | stdout/stderr of the workload (contains `SUCCESS` / `FAIL` / `RETRY` for E6) |
| `monitor.log` | raw bpftrace output (including `Lost N events` warnings, if any) |
| `phases.csv` | only `ebpf_tracepoint_uprobe`: `function,event,time_ns` with `event` = `ENTER`/`EXIT`, `time_ns` from bpftrace `nsecs` (same clock as `time_bins`) |

## Files written by the experiment scripts
| File | Content |
|---|---|
| `runs.csv` | `experiment,cell,rep,start_iso,result,exit_code,run_dir` - one row per run |
| `environment_snapshot.txt` | kernel, bpftrace version, memory, CPUs, config at start |
| `<experiment>/<cell>/last_console.txt` | console output of the latest run of that cell |

## Analysis outputs
| File | Made by | Content |
|---|---|---|
| `summary_e6.csv` | `summarize_e6.py` | SUCCESS / FAIL / RETRY / ... per experiment and cell |
| `monitor_runs.csv` | `summarize_monitor.py` | one row per run: event counts, events/s, lost events, phase times |
| `figures/` | `compare.py` | control event rates, tracepoint vs uprobe, userspace phase times |

## Legacy scripts
`monitors/legacy/` holds the first bpftrace scripts (`light.bt`, `detailed.bt`,
`run_monitor.sh`, `light_to_csv.py`), kept for the monitoring-overhead experiment.
They are not used by the three experiments above.
