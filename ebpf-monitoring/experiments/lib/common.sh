#!/usr/bin/env bash
# Shared helpers. Source this file; do not execute it.
#
# Files written to $RESULTS_DIR:
#   runs.csv                  one row per finished run (see docs/MONITORS.md)
#   progress.log              START / END line for every run, written and synced BEFORE
#                             the run starts, with the kernel uptime so that dmesg
#                             timestamps ([ 3820.32 ]) can be matched to a run
#   incidents/<id>/           everything captured when a run hits a kernel error or hangs
#   environment_snapshot.txt  environment at the start
#
# Result labels that do NOT count as a completed run (the same rep is redone on resume):
#   KERNEL_ERROR  new BUG / Oops / WARNING in dmesg, or new taint flags   -> batch stops
#   HANG          run did not finish within RUN_HARD_TIMEOUT, or a process could not
#                 be killed (monitor exit code 3)                         -> batch stops
#   ERROR         monitor/tool failure; batch stops after MAX_CONSECUTIVE_ERRORS in a row

RUNS_CSV=""
PROGRESS_LOG=""
EXIT_STOP=2            # exit code of an experiment script that stopped on purpose

# taint bits (Documentation/admin-guide/tainted-kernels.rst):
#   7 = D (kernel died: oops/BUG), 9 = W (WARN), 14 = L (soft lockup)
TAINT_BAD_MASK=$(( (1 << 7) | (1 << 9) | (1 << 14) ))
KERNEL_ERR_RE='BUG:|kernel BUG|Oops|general protection fault|WARNING: CPU|Kernel panic|watchdog: BUG|rcu_sched self-detected stall|rcu: INFO|blocked for more than'

log() { echo "[$(date +%H:%M:%S)] $*"; }

uptime_s() { cut -d' ' -f1 /proc/uptime; }
taint_value() { cat /proc/sys/kernel/tainted 2>/dev/null || echo 0; }
taint_flags() {   # human readable, e.g. "D W O E"
    local t=$1 out="" i letters="PFSRMBUDAWCIOELKXT"
    for ((i = 0; i < ${#letters}; i++)); do
        (( t & (1 << i) )) && out+="${letters:i:1} "
    done
    echo "${out:-none}"
}

progress() {   # append one line and force it to disk (survives a VM freeze)
    echo "$(date -Is) uptime=$(uptime_s) $*" >> "$PROGRESS_LOG"
    sync "$PROGRESS_LOG" 2>/dev/null || sync
}

# dmesg lines with a kernel timestamp >= $1 (seconds since boot)
dmesg_since() {
    sudo dmesg 2>/dev/null | awk -v t="$1" '
        match($0, /^\[ *[0-9]+\.[0-9]+\]/) {
            keep = (substr($0, RSTART + 1, RLENGTH - 2) + 0 >= t)
        }
        keep'    # lines without a timestamp follow the previous line
}

# Refuse to start on a kernel that already oopsed / warned since boot.
check_kernel_clean() {
    local t; t=$(taint_value)
    if (( t & TAINT_BAD_MASK )); then
        log "Kernel is already tainted since boot: $t ($(taint_flags "$t"))."
        sudo dmesg 2>/dev/null | grep -nE "$KERNEL_ERR_RE" | head -5 | sed 's/^/    /'
        if [ "$ALLOW_TAINTED" = 1 ]; then
            log "ALLOW_TAINTED=1 set: continuing anyway. Results may be invalid."
            return 0
        fi
        log "STOP: reboot the VM, redo the setup (helper.ko, Huge Pages), then run the same command again."
        log "      (set ALLOW_TAINTED=1 only if you are sure this taint is unrelated)"
        return 1
    fi
    return 0
}

init_results() {
    RUNS_CSV="$RESULTS_DIR/runs.csv"
    PROGRESS_LOG="$RESULTS_DIR/progress.log"
    [ "${DRY_RUN:-0}" = 1 ] && return 0     # dry run: create nothing
    mkdir -p "$RESULTS_DIR"
    if [ ! -f "$RUNS_CSV" ]; then
        echo "experiment,cell,rep,start_iso,result,exit_code,run_dir" > "$RUNS_CSV"
    fi
    if [ ! -f "$RESULTS_DIR/environment_snapshot.txt" ]; then
        snapshot_env > "$RESULTS_DIR/environment_snapshot.txt"
    fi
    progress "SESSION_START boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) taint=$(taint_value) script=$(basename "$0")"
    check_kernel_clean || exit "$EXIT_STOP"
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
    echo "taint=$(taint_value)"
    echo "git_commit=$(git -C "$EXP_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "--- config.sh ---"
    cat "$EXP_DIR/config.sh"
}

# Number of VALID runs already recorded for (experiment, cell): used to resume.
done_count() {
    [ -f "$RUNS_CSV" ] || { echo 0; return; }
    awk -F, -v e="$1" -v c="$2" '
        NR > 1 && $1 == e && $2 == c && $5 != "KERNEL_ERROR" && $5 != "HANG" && $5 != "ERROR" {n++}
        END {print n + 0}' "$RUNS_CSV"
}

# Label one finished run from the workload output.
# E6 runs print SUCCESS / FAIL / RETRY (same strings the official eval.py counts).
classify() {
    local kind="$1" rc="$2" rundir="$3"
    local log="$rundir/workload.log" meta="$rundir/metadata.json"
    if [ -f "$meta" ] && grep -q '"timed_out": true' "$meta"; then echo TIMEOUT; return; fi
    if [ "$kind" = "control" ]; then
        [ "$rc" -eq 0 ] && echo OK || echo ERROR
        return
    fi
    if   [ -f "$log" ] && grep -q "SUCCESS" "$log"; then echo SUCCESS
    elif [ -f "$log" ] && grep -q "FAIL"    "$log"; then echo FAIL
    elif [ -f "$log" ] && grep -q "RETRY"   "$log"; then echo RETRY
    elif [ "$rc" -ne 0 ]; then echo ERROR
    else echo UNKNOWN
    fi
}

# Save everything useful for debugging one failed run.
capture_incident() {
    local label="$1" exp="$2" cell="$3" rep="$4" up0="$5" console="$6" rundir="$7"; shift 7
    local id dir
    id="$(date +%Y%m%dT%H%M%S)_${label}_${exp}_${cell}_rep${rep}"
    dir="$RESULTS_DIR/incidents/$id"
    mkdir -p "$dir"
    sleep 2    # let the kernel finish printing the oops
    {
        echo "label=$label"
        echo "experiment=$exp cell=$cell rep=$rep"
        echo "command=$*"
        echo "run_start_uptime=$up0"
        echo "now_uptime=$(uptime_s)"
        echo "now=$(date -Is)"
        echo "taint=$(taint_value) ($(taint_flags "$(taint_value)"))"
        echo "run_dir=${rundir:-none}"
    } > "$dir/info.txt"
    dmesg_since "$up0" > "$dir/dmesg_since_run_start.txt"
    sudo dmesg 2>/dev/null | tail -n 300 > "$dir/dmesg_tail.txt"
    cp "$console" "$dir/console.txt" 2>/dev/null
    [ -n "$rundir" ] && [ -d "$rundir" ] && cp -r "$rundir" "$dir/run_dir" 2>/dev/null
    ps -eo pid,ppid,pgid,stat,wchan:32,etime,cmd > "$dir/ps.txt" 2>&1
    cat /proc/meminfo > "$dir/meminfo.txt" 2>&1
    sudo cat /proc/slabinfo > "$dir/slabinfo.txt" 2>&1
    grep -i huge /proc/meminfo > "$dir/hugepages.txt" 2>&1
    tail -n 20 "$PROGRESS_LOG" > "$dir/progress_tail.txt" 2>/dev/null
    sync
    echo "$dir"
}

# Kill whatever a hung run left behind (best effort; a task stuck in the kernel survives).
cleanup_after_hang() {
    local pid="$1" bin="$2"
    sudo kill -TERM "$pid" 2>/dev/null
    sudo pkill -KILL -x bpftrace 2>/dev/null
    [ -n "$bin" ] && sudo pkill -KILL -f "$bin" 2>/dev/null
    sleep 2
    sudo kill -KILL "$pid" 2>/dev/null
}

halt() {   # print the stop banner and exit the experiment script
    local why="$1" incident="$2"
    log "=================================================================="
    log "STOPPED: $why"
    [ -n "$incident" ] && log "Details saved in: $incident"
    log "What to do: reboot the VM, redo the setup (helper.ko, Huge Pages),"
    log "then run the SAME command again. Finished runs are kept; the failed"
    log "run is not counted and will be redone."
    log "=================================================================="
    progress "HALT reason=\"$why\" incident=${incident:-none}"
    exit "$EXIT_STOP"
}

# run_cell <experiment> <cell> <monitor: tracepoint|uprobe> <kind: control|e6> <reps> -- <command...>
# Runs the command under the monitor until <reps> valid runs are recorded for this cell.
run_cell() {
    local exp="$1" cell="$2" mon="$3" kind="$4" reps="$5"; shift 6
    local cmd=("$@")
    local have todo dir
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
    local rep consecutive_errors=0
    for ((rep = have + 1; rep <= reps; rep++)); do
        local start up0 taint0 rc rundir label pid elapsed console incident monitor_cmd
        start=$(date -Is)
        up0=$(uptime_s)
        taint0=$(taint_value)
        console="$dir/last_console.txt"
        progress "START $exp $cell rep=$rep/$reps cmd=\"${cmd[*]}\""

        if [ "$mon" = tracepoint ]; then
            monitor_cmd=(sudo python3 "$MON_TRACEPOINT" --mode "$MONITOR_MODE" --timeout "$RUN_TIMEOUT"
                         --output-dir "$dir" -- "${cmd[@]}")
        else
            monitor_cmd=(sudo python3 "$MON_UPROBE" --mode "$MONITOR_MODE" --timeout "$RUN_TIMEOUT"
                         --target-binary "${cmd[0]}" --output-dir "$dir" -- "${cmd[@]}")
        fi

        # Run in the background and poll, so a run that never returns cannot block us.
        "${monitor_cmd[@]}" > "$console" 2>&1 &
        pid=$!
        elapsed=0
        while [ -e "/proc/$pid" ] && [ "$elapsed" -lt "$RUN_HARD_TIMEOUT" ]; do
            sleep 1; elapsed=$((elapsed + 1))
        done
        if [ -e "/proc/$pid" ]; then
            cleanup_after_hang "$pid" "${cmd[0]}"
            rc=124
            label=HANG
        else
            wait "$pid"; rc=$?
            label=""
        fi

        rundir=$(ls -1dt "$dir"/e3_* 2>/dev/null | head -1)
        # ignore a run folder that belongs to an earlier run
        if [ -n "$rundir" ] && [ "$(stat -c %Y "$rundir")" -lt "$(date -d "$start" +%s)" ]; then rundir=""; fi

        [ -z "$label" ] && [ "$rc" -eq 3 ] && label=HANG           # monitor: process survived SIGKILL

        # Kernel check: new error lines in dmesg, or new bad taint bits.
        local new_err taint1
        new_err=$(dmesg_since "$up0" | grep -cE "$KERNEL_ERR_RE")
        taint1=$(taint_value)
        if [ "${new_err:-0}" -gt 0 ] || (( (taint1 & ~taint0) & TAINT_BAD_MASK )); then
            label=KERNEL_ERROR
        fi
        [ -z "$label" ] && label=$(classify "$kind" "$rc" "$rundir")

        echo "$exp,$cell,$rep,$start,$label,$rc,${rundir#$RESULTS_DIR/}" >> "$RUNS_CSV"
        progress "END $exp $cell rep=$rep/$reps result=$label exit=$rc taint=$taint1"
        log "$exp/$cell rep $rep/$reps -> $label (exit $rc)"

        case "$label" in
            KERNEL_ERROR)
                incident=$(capture_incident "$label" "$exp" "$cell" "$rep" "$up0" "$console" "$rundir" "${cmd[@]}")
                halt "kernel error during $exp/$cell rep $rep (taint $taint0 -> $taint1, $new_err new error lines in dmesg)" "$incident" ;;
            HANG)
                incident=$(capture_incident "$label" "$exp" "$cell" "$rep" "$up0" "$console" "$rundir" "${cmd[@]}")
                halt "run $exp/$cell rep $rep did not finish (exit $rc after ${elapsed}s)" "$incident" ;;
            ERROR)
                consecutive_errors=$((consecutive_errors + 1))
                cp "$console" "$dir/error_console_rep${rep}.txt" 2>/dev/null
                if [ "$consecutive_errors" -ge "$MAX_CONSECUTIVE_ERRORS" ]; then
                    incident=$(capture_incident "$label" "$exp" "$cell" "$rep" "$up0" "$console" "$rundir" "${cmd[@]}")
                    halt "$consecutive_errors consecutive ERROR runs in $exp/$cell" "$incident"
                fi
                rep=$((rep - 1)) ;;      # ERROR is not counted: redo this rep
            *)
                consecutive_errors=0 ;;
        esac
        sleep "$SLEEP_BETWEEN"
    done
}
