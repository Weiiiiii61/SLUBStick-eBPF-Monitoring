# Results

Raw output (`runs.csv`, per-run folders, `environment_snapshot.txt`) is written to the
directory given by `RESULTS_DIR` / `--results-dir` (default `~/ebpf_results/<host>_<date>`)
and is **not** committed.

Commit only small derived files: `summary_e6.csv`, `monitor_runs.csv`, `figures/`, and the
filled `ENVIRONMENT_TEMPLATE.md`. Put them in a subfolder named after the run, e.g.
`results/2026-12-xx_<host>/`.
