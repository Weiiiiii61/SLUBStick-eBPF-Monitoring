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
- **Kernel errors during E6:** SLUBStick deliberately corrupts slab state and can
  occasionally break the kernel (seen once in the plain, unmonitored E6 runs, and in a
  monitored run where the kernel reported `kernel BUG at mm/slub.c:435` from
  `helper_ioctl -> kfree`, followed by a crash in `bpf_map_free_deferred` while bpftrace
  freed its maps). Whether eBPF monitoring makes this more frequent is not yet known.
  The runner now detects new kernel errors after every run, stops, and asks for a reboot;
  see the `KERNEL_ERROR` / `HANG` labels in `EXPERIMENT_DESIGN.md`.
- **Fixed in the monitors:** the workload used to drop privileges with `preexec_fn`, which
  can deadlock while the bpftrace reader thread runs; it now uses `Popen(user=, group=,
  extra_groups=)`. The final waits after `SIGKILL` used to have no timeout and could block
  forever on a task stuck in the kernel; they are now bounded (exit code 3).
- **RETRY:** a run whose timing side channel found no usable start is `RETRY`, not `FAIL`.
- **Interpretation:** many allocation events do not mean the attack succeeded.
