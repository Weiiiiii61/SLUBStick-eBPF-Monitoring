#!/usr/bin/env bash
# Wrapper that runs all experiments in order (like the official do_eval.sh).
#
#   ./run_all.sh                        controls, then the PUD cells of both E6 experiments,
#                                       then the PMD cells of both (see "Order" below)
#   ./run_all.sh --only controls        controls | ebpf-tracepoint | ebpf-tracepoint-uprobe
#   ./run_all.sh --part pud             only the PUD cells (pmd: only the PMD cells)
#   ./run_all.sh --reps 3               small smoke test (overrides all repetition counts)
#   ./run_all.sh --dry-run              print what would run, change nothing
#   ./run_all.sh --results-dir DIR      choose the output directory
# Run as a normal user (not root); the scripts call sudo themselves.
# Exit code 2 = stopped on purpose (kernel error, hang, repeated errors): reboot the VM,
# redo the setup, and run the same command again to continue.
#
# Order: PUD attack runs must never follow PMD attack runs on the same boot (this was seen
# to break the kernel at once, with or without a monitor). So all PUD cells of experiments
# 2 and 3 run first, and all PMD cells afterwards. If a PMD phase has started and you need
# to run PUD cells later, reboot first; the scripts refuse to start a PUD cell otherwise.
set -uo pipefail
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ONLY=all
PART=all
while [ $# -gt 0 ]; do
    case "$1" in
        --only)        ONLY="$2"; shift 2;;
        --part)        PART="$2"; shift 2;;
        --reps)        export C_REPS="$2" PUD_REPS="$2" PMD_REPS="$2"; shift 2;;
        --dry-run)     export DRY_RUN=1; shift;;
        --results-dir) export RESULTS_DIR="$2"; shift 2;;
        -h|--help)     sed -n '2,18p' "$0"; exit 0;;
        *) echo "unknown option: $1"; exit 1;;
    esac
done

case "$ONLY" in all|controls|ebpf-tracepoint|ebpf-tracepoint-uprobe) ;; *) echo "unknown --only value: $ONLY"; exit 1;; esac
case "$PART" in all|pud|pmd) ;; *) echo "unknown --part value: $PART (use pud or pmd)"; exit 1;; esac

if [ "${DRY_RUN:-0}" != 1 ]; then
    bash "$EXP_DIR/../tools/check_env.sh" || { echo "Environment check failed; fix the items above first."; exit 1; }
fi

# controls (no PUD/PMD attack): only when the whole matrix, or controls alone, is requested
if [ "$PART" = all ]; then
    case "$ONLY" in all|controls) bash "$EXP_DIR/01_controls_c0_c3.sh" || exit $?;; esac
fi

if [ "$PART" = all ]; then PARTS="pud pmd"; else PARTS="$PART"; fi
for part in $PARTS; do
    case "$ONLY" in all|ebpf-tracepoint)        E6_PART=$part bash "$EXP_DIR/02_e6_ebpf_tracepoint.sh" || exit $?;; esac
    case "$ONLY" in all|ebpf-tracepoint-uprobe) E6_PART=$part bash "$EXP_DIR/03_e6_ebpf_tracepoint_uprobe.sh" || exit $?;; esac
done
echo "All requested experiments finished."
