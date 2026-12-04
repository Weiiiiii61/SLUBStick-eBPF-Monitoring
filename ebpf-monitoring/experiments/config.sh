#!/usr/bin/env bash
# Single source of truth for every experiment parameter.
# Edit only this file (or override with environment variables / run_all.sh flags).

# --- Paths -------------------------------------------------------------
# Directory of the official exploits checkout inside the evaluation VM.
EXPLOITS_DIR="${EXPLOITS_DIR:-$HOME/exploits}"
PUD_BIN="${PUD_BIN:-$EXPLOITS_DIR/userspace/eval_pud.elf}"
PMD_BIN="${PMD_BIN:-$EXPLOITS_DIR/userspace/eval_pmd.elf}"

# Root of this folder's monitors (do not change).
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MON_TRACEPOINT="${MON_TRACEPOINT:-$EXP_DIR/../monitors/ebpf_tracepoint.py}"
MON_UPROBE="${MON_UPROBE:-$EXP_DIR/../monitors/ebpf_tracepoint_uprobe.py}"

# All output goes below this directory (one runs.csv + one folder per experiment).
RESULTS_DIR="${RESULTS_DIR:-$HOME/ebpf_results/$(hostname)_$(date +%Y%m%d)}"

# --- E6 parameters: identical to the official do_eval.sh ----------------
PUD_SIZES=(8 16 32 64 96 128 256)
PMD_SIZES=(512 1024 2048 4096)
PUD_REPS="${PUD_REPS:-1024}"      # official do_eval_pud*.sh
PMD_REPS="${PMD_REPS:-128}"       # official do_eval_pmd*.sh
# Each size is run twice: with CPU pinning (default) and without (extra arg "0").

# --- Control groups C0-C3 ----------------------------------------------
C_REPS="${C_REPS:-30}"
C_DURATION="${C_DURATION:-10}"    # seconds each control workload runs
# TODO(confirm with the C0-C3 spec): the stress-ng commands below are proposals.
C0_CMD="/usr/bin/sleep ${C_DURATION}"
C1_CMD="stress-ng --cpu 2 --timeout ${C_DURATION}s"
C2_CMD="stress-ng --vm 1 --vm-bytes 256M --timeout ${C_DURATION}s"
C3_CMD="stress-ng --sock 2 --timeout ${C_DURATION}s"

# --- Misc ----------------------------------------------------------------
RUN_TIMEOUT="${RUN_TIMEOUT:-120}"        # seconds; passed to the monitor as --timeout
# Hard limit for one whole run (monitor start + workload + teardown). If a run is still
# alive after this, it is labelled HANG and the batch stops (the kernel is probably broken).
RUN_HARD_TIMEOUT="${RUN_HARD_TIMEOUT:-$((RUN_TIMEOUT + 120))}"
# Stop the batch after this many consecutive ERROR runs (monitor or tool failures).
MAX_CONSECUTIVE_ERRORS="${MAX_CONSECUTIVE_ERRORS:-3}"
# Refuse to start if the kernel is already tainted by an oops/warning since boot.
# Set to 1 only if you know the existing taint is unrelated.
ALLOW_TAINTED="${ALLOW_TAINTED:-0}"
SLEEP_BETWEEN="${SLEEP_BETWEEN:-0}"      # seconds paused after every run; default 0 matches the official do_eval scripts (no pause). Set to 1+ if the VM needs a pause between runs.
MONITOR_MODE="detailed"                  # the only mode used in these experiments

# --- Run order (PUD must come before PMD on every boot) ---------------------------------
# Starting PUD attack runs after PMD attack runs, without a reboot in between, was seen to
# make the kernel warn / hit a BUG at once (also with no monitor attached). Experiments 2
# and 3 can therefore run only one part of the E6 matrix: all | pud | pmd. run_all.sh uses
# this to run every PUD cell of both experiments first and every PMD cell afterwards.
E6_PART="${E6_PART:-all}"
# The runner refuses to start a PUD cell once a PMD run has happened since boot.
# Set to 1 only to reproduce the problem on purpose.
ALLOW_PMD_THEN_PUD="${ALLOW_PMD_THEN_PUD:-0}"
ORDER_STATE_FILE="${ORDER_STATE_FILE:-/tmp/ebpf_monitoring_attack_order_$(id -u).state}"
