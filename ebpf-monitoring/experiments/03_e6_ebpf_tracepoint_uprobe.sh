#!/usr/bin/env bash
# Experiment 3: official E6 (PUD + PMD, with and without CPU pinning, all object
# sizes and repetition counts of the official do_eval.sh) run under the
# ebpf_tracepoint_uprobe monitor (ebpf_tracepoint_uprobe.py).
# Resumable: re-run the same command after an interruption.
# E6_PART=pud|pmd runs only that part; PUD must always run before PMD on a boot
# (see config.sh); run_all.sh takes care of the order.
set -uo pipefail
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$EXP_DIR/config.sh"
source "$EXP_DIR/lib/common.sh"
check_e6_part
init_results

EXP=ebpf_tracepoint_uprobe
case "$E6_PART" in all|pud)
    for size in "${PUD_SIZES[@]}"; do
        run_cell "$EXP" "pud_${size}_pin"   uprobe e6 "$PUD_REPS" -- "$PUD_BIN" "$size"
        run_cell "$EXP" "pud_${size}_nopin" uprobe e6 "$PUD_REPS" -- "$PUD_BIN" "$size" 0
    done
;;
esac
case "$E6_PART" in all|pmd)
    for size in "${PMD_SIZES[@]}"; do
        run_cell "$EXP" "pmd_${size}_pin"   uprobe e6 "$PMD_REPS" -- "$PMD_BIN" "$size"
        run_cell "$EXP" "pmd_${size}_nopin" uprobe e6 "$PMD_REPS" -- "$PMD_BIN" "$size" 0
    done
;;
esac
log "ebpf_tracepoint_uprobe done. Results: $RESULTS_DIR"
