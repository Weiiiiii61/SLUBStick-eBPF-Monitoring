#!/usr/bin/env bash
# Experiment 1: control groups C0-C3 (idle + three stress workloads), each under the
# ebpf_tracepoint monitor. Resumable: re-run the same command after an interruption.
set -uo pipefail
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$EXP_DIR/config.sh"
source "$EXP_DIR/lib/common.sh"
init_results

EXP=controls
declare -A CMDS=([C0_idle]="$C0_CMD" [C1_cpu_stress]="$C1_CMD" [C2_mem_stress]="$C2_CMD" [C3_socket_stress]="$C3_CMD")
for cell in C0_idle C1_cpu_stress C2_mem_stress C3_socket_stress; do
    read -r -a cmd <<< "${CMDS[$cell]}"
    run_cell "$EXP" "$cell" tracepoint control "$C_REPS" -- "${cmd[@]}"
done
log "controls done. Results: $RESULTS_DIR"
