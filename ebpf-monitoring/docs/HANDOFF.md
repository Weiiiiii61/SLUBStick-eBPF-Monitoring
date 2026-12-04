# Hand-off runbook

Everything below runs inside the official evaluation VM as a **normal user with sudo**
(do not run the scripts as root: the monitor drops privileges for the workload).

## 1. Get the code
```bash
git clone <this repository>
cd SLUBStick-eBPF-Monitoring/ebpf-monitoring
```

## 2. Prepare
1. Bring the VM to the same state you used for the official `do_eval.sh` run
   (exploits built, `helper.ko` loaded, required system settings applied).
2. Install the extras: `sudo apt install bpftrace stress-ng`.
3. Check: `bash tools/check_env.sh` - every line must be `[ OK ]`
   (a `[WARN]` about uprobe symbols means experiment 3 will have no `phases.csv`; tell us).
4. Optional: confirm the C1-C3 `stress-ng` commands in `experiments/config.sh` match the
   control-group specification.

## 3. Smoke test (a few minutes)
```bash
cd experiments
./run_all.sh --dry-run          # lists every cell and the number of runs
./run_all.sh --reps 3 --results-dir ~/ebpf_smoke
```
Open `~/ebpf_smoke/runs.csv`: there should be one row per run with a `result`
(`SUCCESS`, `FAIL`, `RETRY` for E6; `OK` for controls). Look at one run folder, e.g.
`ls ~/ebpf_smoke/ebpf_tracepoint_uprobe/pud_8_pin/e3_*/` - it should contain
`events.csv`, `time_bins.csv`, `histograms.csv`, `metadata.json`, `monitor.log`,
`workload.log` and (uprobe experiment) `phases.csv`. Please note how long the smoke test took.

## 4. Full run
```bash
nohup ./run_all.sh > run_all.log 2>&1 &
tail -f run_all.log
```
- **Run order:** `run_all.sh` runs the controls, then the PUD cells of both E6 experiments,
  then the PMD cells of both. This order matters, see "PUD must run before PMD" below.
- Each experiment can also be started alone: `./run_all.sh --only controls`
  (`ebpf-tracepoint`, `ebpf-tracepoint-uprobe`), and only the PUD or PMD cells with
  `--part pud` / `--part pmd`.
- **Resumable:** if the VM or the run stops, start the same command again; finished runs
  are counted from `runs.csv` and are not repeated.
- Results go to `~/ebpf_results/<hostname>_<date>/` unless you pass `--results-dir`.
- **Expected runtime (estimates — measure with `--reps 3` first):** in a `--reps 1` smoke
  test each PUD run took about 2 s and each PMD run about 4 s, including eBPF monitor
  start-up. (That smoke test still used a 1 s pause between runs, which accounts for about
  half of the 2 s figure; the default is now no pause.) At those rates each of experiments 2
  and 3 is expected to take roughly 5-6 hours, the controls about 25 minutes, and all three
  together roughly 10-12 hours.
- By default there is now no pause between runs (matching the official `do_eval` scripts).
  To re-enable a pause, run `SLEEP_BETWEEN=1 ./run_all.sh` (seconds).

## PUD must run before PMD (important)
Starting PUD attack runs **after** PMD attack runs on the same boot was seen to make the
kernel report a warning or `kernel BUG at mm/slub.c:435` on the very first PUD runs, even
with no monitor attached. The official `do_eval.sh` order (all PUD, then all PMD) does not
hit this. Therefore:
- Use `./run_all.sh` as is. It runs every PUD cell of both experiments first and every PMD
  cell afterwards.
- If you split the work yourself (`--only`, `--part`), run all PUD parts first and all PMD
  parts last, and **reboot between a PMD phase and any later PUD phase**.
- The scripts remember per boot that a PMD run started and refuse to start a PUD cell after
  that (`STOPPED: refusing to start pud_...`, exit code 2, nothing is run). Reboot, redo the
  setup and run the same command again. `tools/check_env.sh` also warns about this.
- Resuming is safe: after a stop in the PMD phase, reboot and run the same command; finished
  PUD cells are skipped and the PMD cells continue.

## If the run stops by itself (kernel error, hang)
SLUBStick can occasionally break the guest kernel. After every run the scripts check
`dmesg` and the kernel taint flags; if something went wrong they stop with a banner like
```
STOPPED: kernel error during ebpf_tracepoint/pud_8_pin rep 37 ...
Details saved in: ~/ebpf_results/<dir>/incidents/<...>
```
and exit with code 2. Then:
1. Reboot the VM (a kernel that has oopsed cannot be trusted).
2. Redo the official setup (load `helper.ko`, Huge Pages, ...).
3. Run **the same command** again. Finished runs are kept; the failed run is recorded as
   `KERNEL_ERROR` / `HANG` in `runs.csv` but not counted, and is redone.

The scripts also refuse to start if the kernel already reports an oops or warning since
boot (`tools/check_env.sh` shows this too) - reboot first.
If the whole VM freezes instead, the last `START` line in `progress.log` tells which run
was active.

## 5. Hand the results back
1. Fill in `docs/ENVIRONMENT_TEMPLATE.md` (one copy per machine).
2. Archive the whole results directory:
   `tar czf ebpf_results.tar.gz -C ~/ebpf_results .`
3. Optionally run the analysis (on any machine with Python 3):
   ```bash
   python3 analysis/summarize_e6.py ~/ebpf_results/<dir>
   python3 analysis/summarize_monitor.py ~/ebpf_results/<dir>
   python3 analysis/compare.py ~/ebpf_results/<dir>
   ```
   and commit only the small summary files (`summary_e6.csv`, `monitor_runs.csv`,
   `figures/`) on a branch named `results/<your-name>-<date>`. Raw run folders are shared
   as the archive, not through git.

## If something goes wrong
Send us `runs.csv`, `progress.log`, `environment_snapshot.txt`, the last 50 lines of
`run_all.log`, and the whole `incidents/` folder (or, if there is none,
`<results>/<experiment>/<cell>/last_console.txt` of the failing cell).
