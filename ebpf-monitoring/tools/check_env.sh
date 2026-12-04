#!/usr/bin/env bash
# Pre-flight check. Only reads state; never changes system settings.
EXP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../experiments" && pwd)"
source "$EXP_DIR/config.sh"
fail=0
ok()  { echo "  [ OK ] $*"; }
bad() { echo "  [FAIL] $*"; fail=1; }

echo "Checking environment..."
[ "$(id -u)" -ne 0 ] && ok "running as normal user" || bad "run as a normal user, not root (the scripts use sudo)"
sudo -n true 2>/dev/null || sudo -v 2>/dev/null && ok "sudo available" || bad "sudo not available"
command -v bpftrace >/dev/null && ok "bpftrace $(bpftrace --version 2>&1)" || bad "bpftrace not installed"
command -v python3  >/dev/null && ok "python3" || bad "python3 not installed"
command -v stress-ng >/dev/null && ok "stress-ng" || bad "stress-ng not installed (needed for C1-C3)"
for ev in kmalloc kfree mm_page_alloc mm_page_free; do
    sudo test -d "/sys/kernel/tracing/events/kmem/$ev" -o -d "/sys/kernel/debug/tracing/events/kmem/$ev" \
        && ok "tracepoint kmem:$ev" || bad "tracepoint kmem:$ev missing"
done
[ -e /dev/helper ] && ok "/dev/helper present" || bad "/dev/helper missing (load helper.ko as in the official setup)"
for b in "$PUD_BIN" "$PMD_BIN"; do
    [ -x "$b" ] && ok "$b" || bad "$b not found or not executable"
    nm -C "$b" 2>/dev/null | grep -q "alloc_objs" && ok "  uprobe symbols found in $(basename "$b")" \
        || echo "  [WARN] alloc_objs symbols not found in $(basename "$b") (needed for ebpf_tracepoint_uprobe)"
done
sudo dmesg >/dev/null 2>&1 && ok "dmesg readable with sudo" || bad "cannot read dmesg with sudo (needed for kernel error detection)"
taint=$(cat /proc/sys/kernel/tainted 2>/dev/null || echo 0)
if (( taint & ((1 << 7) | (1 << 9) | (1 << 14)) )); then
    bad "kernel already tainted by an oops/warning since boot (tainted=$taint): reboot first"
else
    ok "kernel not tainted by oops/warning (tainted=$taint)"
fi
boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if [ "$(cat "$ORDER_STATE_FILE" 2>/dev/null)" = "$boot_id pmd" ]; then
    echo "  [WARN] PMD attack runs already happened since this boot: PUD cells will be refused until you reboot"
fi
avail_gb=$(df -P "$HOME" | awk 'NR==2{print int($4/1048576)}')
[ "$avail_gb" -ge 5 ] && ok "free disk ${avail_gb} GB" || bad "less than 5 GB free disk"
echo "  [info] nr_hugepages=$(cat /proc/sys/vm/nr_hugepages 2>/dev/null) (not modified by these scripts)"
exit $fail
