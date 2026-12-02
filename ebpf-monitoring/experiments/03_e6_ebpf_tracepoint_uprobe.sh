#!/usr/bin/env bash
# Experiment 3: official E6 (PUD + PMD, with and without CPU pinning, all object
# sizes and repetition counts of the official do_eval.sh) run under the
# ebpf_tracepoint_uprobe monitor (ebpf_tracepoint_uprobe.py).
# Resumable: re-run the same command after an interruption.
set -uo pipefail
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$EXP_DIR/config.sh"
source "$EXP_DIR/lib/common.sh"
init_results

EXP=ebpf_tracepoint_uprobe
for size in "${PUD_SIZES[@]}"; do
    run_cell "$EXP" "pud_${size}_pin"   uprobe e6 "$PUD_REPS" -- "$PUD_BIN" "$size"
    run_cell "$EXP" "pud_${size}_nopin" uprobe e6 "$PUD_REPS" -- "$PUD_BIN" "$size" 0
done
for size in "${PMD_SIZES[@]}"; do
    run_cell "$EXP" "pmd_${size}_pin"   uprobe e6 "$PMD_REPS" -- "$PMD_BIN" "$size"
    run_cell "$EXP" "pmd_${size}_nopin" uprobe e6 "$PMD_REPS" -- "$PMD_BIN" "$size" 0
done
log "ebpf_tracepoint_uprobe done. Results: $RESULTS_DIR"
