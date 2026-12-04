#!/usr/bin/env bash
# Wrapper that runs all experiments in order (like the official do_eval.sh).
#
#   ./run_all.sh                        run experiments 1 -> 2 -> 3
#   ./run_all.sh --only controls        controls | ebpf-tracepoint | ebpf-tracepoint-uprobe
#   ./run_all.sh --reps 3               small smoke test (overrides all repetition counts)
#   ./run_all.sh --dry-run              print what would run, change nothing
#   ./run_all.sh --results-dir DIR      choose the output directory
# Run as a normal user (not root); the scripts call sudo themselves.
# Exit code 2 = stopped on purpose (kernel error, hang, repeated errors): reboot the VM,
# redo the setup, and run the same command again to continue.
set -uo pipefail
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ONLY=all
while [ $# -gt 0 ]; do
    case "$1" in
        --only)        ONLY="$2"; shift 2;;
        --reps)        export C_REPS="$2" PUD_REPS="$2" PMD_REPS="$2"; shift 2;;
        --dry-run)     export DRY_RUN=1; shift;;
        --results-dir) export RESULTS_DIR="$2"; shift 2;;
        -h|--help)     sed -n '2,9p' "$0"; exit 0;;
        *) echo "unknown option: $1"; exit 1;;
    esac
done

if [ "${DRY_RUN:-0}" != 1 ]; then
    bash "$EXP_DIR/../tools/check_env.sh" || { echo "Environment check failed; fix the items above first."; exit 1; }
fi

case "$ONLY" in all|controls)               bash "$EXP_DIR/01_controls_c0_c3.sh" || exit $?;; esac
case "$ONLY" in all|ebpf-tracepoint)        bash "$EXP_DIR/02_e6_ebpf_tracepoint.sh" || exit $?;; esac
case "$ONLY" in all|ebpf-tracepoint-uprobe) bash "$EXP_DIR/03_e6_ebpf_tracepoint_uprobe.sh" || exit $?;; esac
case "$ONLY" in all|controls|ebpf-tracepoint|ebpf-tracepoint-uprobe) ;; *) echo "unknown --only value: $ONLY"; exit 1;; esac
echo "All requested experiments finished."
