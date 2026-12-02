# Setup

The experiments run inside the **official SLUBStick evaluation environment** (official VM image,
official `exploits/` build, `helper.ko` loaded, and the system settings the official
`do_eval.sh` requires). Follow the official README for all of that. This repository does
not change those settings.

## Additional requirements
| Tool | Used for | Install (Ubuntu 22.04) |
|---|---|---|
| `bpftrace` | the monitors | `sudo apt install bpftrace` |
| `stress-ng` | control groups C1-C3 | `sudo apt install stress-ng` |
| `python3` | monitors and wrappers | preinstalled |
| `pandas`, `matplotlib` | analysis only (can run on another machine) | `pip install -r analysis/requirements.txt` |

The monitors need the kernel tracepoints `kmem:kmalloc`, `kmem:kfree`, `kmem:mm_page_alloc`,
`kmem:mm_page_free` and BPF support. bpftrace 0.14 (Ubuntu 22.04) is supported; the monitor
scripts do not use `BEGIN`/`END` blocks.

## Pre-flight check
```bash
bash ebpf-monitoring/tools/check_env.sh
```
It only reads the system state and prints `[ OK ]` / `[FAIL]` per item.

## Configuration
Edit `experiments/config.sh` if your checkout is not at `~/exploits`
(`EXPLOITS_DIR`) or to change the output location (`RESULTS_DIR`).
