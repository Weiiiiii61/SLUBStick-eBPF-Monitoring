# Known issues and limitations

- **Workload working directory:** `ebpf_tracepoint*.py` start the workload with the
  invoking user's home directory as working directory, so relative paths such as
  `./userspace/eval_pmd.elf` fail. The experiment scripts always pass absolute paths.
- **VM-wide scope:** the monitors count kernel events of the whole VM, not only the
  workload's. Compare against the C0 idle control to estimate background activity.
- **Startup noise:** the first time bin may contain monitor start-up activity.
- **bpftrace 0.14:** no `BEGIN`/`END` blocks; readiness is signalled by an `interval:ms:200`
  probe (`MONITOR_READY`).
- **Lost events:** under very high event rates bpftrace can drop events; `monitor.log`
  then contains `Lost N events` and `summarize_monitor.py` reports it in `lost_events`.
  Report these runs rather than discarding them.
- **uprobe symbols:** `ebpf_tracepoint_uprobe` needs `alloc_objs`, `timed_alloc_objs`,
  `free_objs_and_alloc_mmap` to be present (not inlined/stripped) in the attack binary;
  `tools/check_env.sh` warns if they are not found.
- **Per-run overhead:** every run starts and stops its own bpftrace session, which adds
  a few seconds per run; plan the total time accordingly (use `--reps 3` to measure it).
- **RETRY:** a run whose timing side channel found no usable start is `RETRY`, not `FAIL`.
- **Interpretation:** many allocation events do not mean the attack succeeded.
