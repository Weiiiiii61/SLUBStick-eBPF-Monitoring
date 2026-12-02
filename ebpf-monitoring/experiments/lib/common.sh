#!/usr/bin/env bash
# Shared helpers. Source this file; do not execute it.

RUNS_CSV=""

log() { echo "[$(date +%H:%M:%S)] $*"; }

init_results() {
    RUNS_CSV="$RESULTS_DIR/runs.csv"
    [ "${DRY_RUN:-0}" = 1 ] && return 0     # dry run: create nothing
    mkdir -p "$RESULTS_DIR"
    if [ ! -f "$RUNS_CSV" ]; then
        echo "experiment,cell,rep,start_iso,result,exit_code,run_dir" > "$RUNS_CSV"
    fi
    if [ ! -f "$RESULTS_DIR/environment_snapshot.txt" ]; then
        snapshot_env > "$RESULTS_DIR/environment_snapshot.txt"
    fi
}

snapshot_env() {
    echo "date=$(date -Is)"
    echo "host=$(hostname)"
    echo "kernel=$(uname -a)"
    echo "bpftrace=$(bpftrace --version 2>&1)"
    echo "python=$(python3 --version 2>&1)"
    echo "stress-ng=$(stress-ng --version 2>&1 | head -1)"
    echo "mem_total_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo)"
    echo "cpus=$(nproc)"
    echo "hugepages=$(cat /proc/sys/vm/nr_hugepages 2>/dev/null)"
    echo "git_commit=$(git -C "$EXP_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "--- config.sh ---"
    cat "$EXP_DIR/config.sh"
}

# Number of runs already recorded for (experiment, cell): used to resume.
done_count() {
    [ -f "$RUNS_CSV" ] || { echo 0; return; }
    awk -F, -v e="$1" -v c="$2" 'NR>1 && $1==e && $2==c {n++} END{print n+0}' "$RUNS_CSV"
}

# Label one finished run from the workload output.
# E6 runs print SUCCESS / FAIL / RETRY (same strings the official eval.py counts).
classify() {
    local kind="$1" rc="$2" rundir="$3"
    if [ "$kind" = "control" ]; then
        [ "$rc" -eq 0 ] && echo OK || echo ERROR
        return
    fi
    local log="$rundir/workload.log"
    if   [ -f "$log" ] && grep -q "SUCCESS" "$log"; then echo SUCCESS
    elif [ -f "$log" ] && grep -q "FAIL"    "$log"; then echo FAIL
    elif [ -f "$log" ] && grep -q "RETRY"   "$log"; then echo RETRY
    elif [ "$rc" -ne 0 ]; then echo ERROR
    else echo UNKNOWN
    fi
}

# run_cell <experiment> <cell> <monitor: tracepoint|uprobe> <kind: control|e6> <reps> -- <command...>
# Runs the command under the monitor until <reps> runs are recorded for this cell.
run_cell() {
    local exp="$1" cell="$2" mon="$3" kind="$4" reps="$5"; shift 6
    local cmd=("$@")
    local have want todo dir
    have=$(done_count "$exp" "$cell")
    todo=$((reps - have))
    if [ "$todo" -le 0 ]; then
        log "$exp/$cell: already complete ($have/$reps)"; return 0
    fi
    if [ "${DRY_RUN:-0}" = 1 ]; then
        log "[dry-run] $exp/$cell: would run $todo more ($have/$reps done): ${cmd[*]}"; return 0
    fi
    dir="$RESULTS_DIR/$exp/$cell"
    mkdir -p "$dir"
    local rep
    for ((rep = have + 1; rep <= reps; rep++)); do
        local start rc rundir label
        start=$(date -Is)
        if [ "$mon" = tracepoint ]; then
            sudo python3 "$MON_TRACEPOINT" --mode "$MONITOR_MODE" --timeout "$RUN_TIMEOUT" \
                --output-dir "$dir" -- "${cmd[@]}" > "$dir/last_console.txt" 2>&1
        else
            sudo python3 "$MON_UPROBE" --mode "$MONITOR_MODE" --timeout "$RUN_TIMEOUT" \
                --target-binary "${cmd[0]}" --output-dir "$dir" -- "${cmd[@]}" > "$dir/last_console.txt" 2>&1
        fi
        rc=$?
        rundir=$(ls -1dt "$dir"/e3_* 2>/dev/null | head -1)
        label=$(classify "$kind" "$rc" "$rundir")
        echo "$exp,$cell,$rep,$start,$label,$rc,${rundir#$RESULTS_DIR/}" >> "$RUNS_CSV"
        log "$exp/$cell rep $rep/$reps -> $label (exit $rc)"
        sleep "$SLEEP_BETWEEN"
    done
}
