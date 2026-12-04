#!/usr/bin/env python3
#
# ebpf_tracepoint_uprobe: ebpf_tracepoint.py plus userspace phase probes.
#
# Identical to ebpf_tracepoint.py except that, when --target-binary is given,
# it adds a uprobe/uretprobe pair on each of alloc_objs(), timed_alloc_objs()
# and free_objs_and_alloc_mmap() of the attack binary, so the entry/exit time
# of each userspace phase (phases.csv) can be lined up with the kernel kmem
# events. Without --target-binary it behaves exactly like ebpf_tracepoint.py.
#
# Check that the symbols exist before a long run:
#   nm -C <eval binary> | grep -E 'alloc_objs|timed_alloc_objs|free_objs_and_alloc_mmap'
# (use `objdump -t` if nm reports no symbols).

import argparse
import csv
import json
import os
import platform
import pwd
import queue
import re
import signal
import subprocess
import sys
import threading

from datetime import datetime, timezone
from pathlib import Path
from time import monotonic

EVENTS = (
    "kmalloc",
    "kfree",
    "mm_page_alloc",
    "mm_page_free",
)

BIN_NS = 100_000_000

# Exit code when a child process could not be killed (see stop_process_group).
EXIT_STUCK = 3

PHASE_FUNCTIONS = (
    "alloc_objs",
    "timed_alloc_objs",
    "free_objs_and_alloc_mmap",
)

COUNT_RE = re.compile(
    r"^@events\[tracepoint:kmem:(\w+)\]:\s*(\d+)$"
)

BIN_RE = re.compile(
    r"^@bins\[tracepoint:kmem:(\w+),\s*(\d+)\]:\s*(\d+)$"
)

BUCKET_RE = re.compile(
    r"^\s*(\[[^\]]+[\)\]])\s+(\d+)\s+\|"
)

PHASE_RE = re.compile(
    r"^PHASE\s+(\w+)\s+(ENTER|EXIT)\s+(\d+)$"
)


def utc_now():
    return datetime.now(timezone.utc)


def make_program(mode, target_binary):

    if mode == "lightweight":

        probes = ",".join(
            "tracepoint:kmem:" + event
            for event in EVENTS
        )

        program = f"""
{probes} {{
    @events[probe] = count();
    @bins[probe, nsecs / {BIN_NS}] = count();
}}
"""

    else:

        probes = ",".join(
            "tracepoint:kmem:" + event
            for event in EVENTS[1:]
        )

        program = f"""
{probes} {{
    @events[probe] = count();
    @bins[probe, nsecs / {BIN_NS}] = count();
}}

tracepoint:kmem:kmalloc {{
    @events[probe] = count();
    @bins[probe, nsecs / {BIN_NS}] = count();

    @requested_bytes = hist(args->bytes_req);
    @allocated_bytes = hist(args->bytes_alloc);
}}
"""

    if target_binary:

        for func in PHASE_FUNCTIONS:

            program += f"""
uprobe:{target_binary}:{func} {{
    printf("PHASE {func} ENTER %lld\\n", nsecs);
}}

uretprobe:{target_binary}:{func} {{
    printf("PHASE {func} EXIT %lld\\n", nsecs);
}}
"""

    program += """
interval:ms:200 {
    if (@ready == 0) {
        @ready = 1;
        printf("MONITOR_READY\\n");
    }
}
"""

    return program


def get_original_user():

    uid = int(os.environ["SUDO_UID"])
    gid = int(os.environ["SUDO_GID"])

    account = pwd.getpwuid(uid)

    return uid, gid, account


def unprivileged_popen_kwargs():

    # Run the workload as the invoking (sudo) user.
    # Uses Popen's built-in user/group/extra_groups (done in C between fork
    # and exec) instead of preexec_fn, which is not safe while the bpftrace
    # reader thread is running (it can deadlock the child before exec).

    uid, gid, account = get_original_user()

    return {
        "user": uid,
        "group": gid,
        "extra_groups": os.getgrouplist(account.pw_name, gid),
    }


# Seconds to wait for a process to exit after SIGKILL before giving up.
# A task stuck in the kernel (D state, or after a kernel BUG) cannot be
# killed; never wait for it forever.
KILL_GRACE_S = 10


def stop_process_group(proc, first_signal, grace, name, stuck):

    """Signal the process group, escalate to SIGKILL, never block forever.

    Returns the exit code, or None if the process could not be reaped
    (it is then recorded in `stuck`)."""

    try:
        os.killpg(proc.pid, first_signal)
    except ProcessLookupError:
        pass

    try:
        return proc.wait(timeout=grace)
    except subprocess.TimeoutExpired:
        pass

    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass

    try:
        return proc.wait(timeout=KILL_GRACE_S)
    except subprocess.TimeoutExpired:
        stuck.append(name)
        return None


def parse_monitor(text):

    counts = dict.fromkeys(EVENTS, 0)

    bins = []

    phases = []

    histograms = {
        "requested_bytes": [],
        "allocated_bytes": [],
    }

    current = None

    for raw in text.splitlines():

        line = raw.strip()

        match = PHASE_RE.fullmatch(line)

        if match:

            func, kind, ts = match.groups()

            phases.append((func, kind, int(ts)))

            current = None
            continue

        match = COUNT_RE.fullmatch(line)

        if match:

            event, count = match.groups()

            if event in counts:
                counts[event] = int(count)

            current = None
            continue

        match = BIN_RE.fullmatch(line)

        if match:

            event, bin_id, count = match.groups()

            if event in EVENTS:

                bins.append((
                    event,
                    int(bin_id),
                    int(count),
                ))

            current = None
            continue

        if line in (
            "@requested_bytes:",
            "@allocated_bytes:",
        ):

            current = line[1:-1]
            continue

        if line.startswith("@"):

            current = None
            continue

        if current is not None:

            match = BUCKET_RE.match(line)

            if match:

                bucket, count = match.groups()

                histograms[current].append((
                    bucket,
                    int(count),
                ))

    return counts, bins, histograms, phases


def run(args):

    if os.geteuid() != 0:
        raise RuntimeError("Please run with sudo.")

    if "SUDO_UID" not in os.environ:
        raise RuntimeError(
            "Run sudo from the normal user account."
        )

    command = list(args.command)

    if command and command[0] == "--":
        command.pop(0)

    if not command:
        raise RuntimeError("No workload specified.")

    started = utc_now()

    run_id = started.strftime(
        "e3_%Y%m%dT%H%M%S_%fZ"
    )

    output = args.output_dir / run_id

    output.mkdir(
        parents=True,
        exist_ok=False,
    )

    uid, gid, account = get_original_user()

    os.chown(output, uid, gid)

    monitor = None
    workload = None

    lines = []
    line_queue = queue.Queue()

    ready = False

    workload_start = None
    workload_end = None

    returncode = None
    timed_out = False
    error = None
    stuck = []

    try:

        monitor = subprocess.Popen(
            [
                "bpftrace",
                "-B",
                "none",
                "-e",
                make_program(args.mode, args.target_binary),
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            start_new_session=True,
        )

        def reader():

            for line in monitor.stdout:
                line_queue.put(line)

            line_queue.put(None)

        thread = threading.Thread(
            target=reader,
            daemon=True,
        )

        thread.start()

        deadline = monotonic() + 30

        while monotonic() < deadline:

            try:
                line = line_queue.get(timeout=0.2)

            except queue.Empty:
                continue

            if line is None:
                raise RuntimeError(
                    "bpftrace exited before READY."
                )

            lines.append(line)

            if line.strip() == "MONITOR_READY":

                ready = True
                break

        if not ready:
            raise RuntimeError(
                "Monitor readiness timeout."
            )

        print("MONITOR_READY", flush=True)

        environment = os.environ.copy()

        environment["HOME"] = account.pw_dir
        environment["USER"] = account.pw_name
        environment["LOGNAME"] = account.pw_name

        workload_start = utc_now()

        with (output / "workload.log").open(
            "w",
            encoding="utf-8",
        ) as log:

            workload = subprocess.Popen(
                command,
                stdout=log,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                cwd=account.pw_dir,
                env=environment,
                **unprivileged_popen_kwargs(),
                start_new_session=True,
            )

            try:

                returncode = workload.wait(
                    timeout=args.timeout
                )

            except subprocess.TimeoutExpired:

                timed_out = True

                returncode = stop_process_group(
                    workload,
                    signal.SIGTERM,
                    5,
                    "workload",
                    stuck,
                )

        workload_end = utc_now()

    except Exception as exc:

        error = str(exc)

    finally:

        if (
            workload
            and workload.poll() is None
            and "workload" not in stuck
        ):

            stop_process_group(
                workload,
                signal.SIGTERM,
                5,
                "workload",
                stuck,
            )

        if monitor:

            # SIGINT lets bpftrace print its maps before exiting.
            stop_process_group(
                monitor,
                signal.SIGINT,
                15,
                "bpftrace",
                stuck,
            )

            thread.join(timeout=5)

            while True:

                try:
                    line = line_queue.get_nowait()

                except queue.Empty:
                    break

                if line is not None:
                    lines.append(line)

        raw = "".join(lines)

        (output / "monitor.log").write_text(
            raw,
            encoding="utf-8",
        )

        counts, bins, histograms, phases = parse_monitor(raw)

        duration = 0

        if workload_start and workload_end:

            duration = (
                workload_end - workload_start
            ).total_seconds()

        metadata = {
            "run_id": run_id,
            "kernel": platform.release(),
            "mode": args.mode,
            "scope": "vm-wide",
            "command": command,
            "target_binary": args.target_binary,
            "monitor_ready": ready,
            "workload_start": (
                workload_start.isoformat()
                if workload_start else None
            ),
            "workload_end": (
                workload_end.isoformat()
                if workload_end else None
            ),
            "duration_s": duration,
            "returncode": returncode,
            "timed_out": timed_out,
            "monitor_returncode": (
                monitor.returncode
                if monitor else None
            ),
            "error": error,
            "stuck_processes": stuck,
            "counts": counts,
        }

        with (output / "metadata.json").open(
            "w",
            encoding="utf-8",
        ) as file:

            json.dump(
                metadata,
                file,
                indent=2,
            )

        with (output / "events.csv").open(
            "w",
            newline="",
        ) as file:

            writer = csv.writer(file)

            writer.writerow([
                "event",
                "count",
            ])

            for event, count in counts.items():

                writer.writerow([
                    event,
                    count,
                ])

        with (output / "time_bins.csv").open(
            "w",
            newline="",
        ) as file:

            writer = csv.writer(file)

            writer.writerow([
                "event",
                "bin_id",
                "time_bin_ns",
                "count",
            ])

            for event, bin_id, count in sorted(
                bins,
                key=lambda value: (
                    value[1],
                    value[0],
                ),
            ):

                writer.writerow([
                    event,
                    bin_id,
                    BIN_NS,
                    count,
                ])

        with (output / "histograms.csv").open(
            "w",
            newline="",
        ) as file:

            writer = csv.writer(file)

            writer.writerow([
                "metric",
                "bucket",
                "count",
            ])

            for metric, values in histograms.items():

                for bucket, count in values:

                    writer.writerow([
                        metric,
                        bucket,
                        count,
                    ])

        with (output / "phases.csv").open(
            "w",
            newline="",
        ) as file:

            writer = csv.writer(file)

            writer.writerow([
                "function",
                "event",
                "time_ns",
            ])

            for func, kind, ts in phases:

                writer.writerow([
                    func,
                    kind,
                    ts,
                ])

        for path in output.iterdir():

            os.chown(
                path,
                uid,
                gid,
            )

        print("RESULTS:", output)
        print("COUNTS:", counts)
        print("PHASES:", len(phases))

        if error:
            print("ERROR:", error)

        if stuck:
            print("STUCK:", ",".join(stuck), flush=True)

    if stuck:
        # A process survived SIGKILL: the kernel is probably broken.
        sys.exit(EXIT_STUCK)

    if (
        error
        or not ready
        or timed_out
        or returncode != 0
    ):
        sys.exit(1)


def main():

    parser = argparse.ArgumentParser()

    parser.add_argument(
        "--mode",
        choices=(
            "lightweight",
            "detailed",
        ),
        default="detailed",
    )

    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path(
            "/home/lmaar/e3_enhanced_results"
        ),
    )

    parser.add_argument(
        "--timeout",
        type=float,
        default=120,
    )

    parser.add_argument(
        "--target-binary",
        type=str,
        default=None,
        help=(
            "Absolute path to the attack binary "
            "(e.g. /home/lmaar/exploits/userspace/eval_pmd.elf). "
            "When given, adds uprobes on alloc_objs/timed_alloc_objs/"
            "free_objs_and_alloc_mmap. Omit to behave exactly like ebpf_tracepoint.py."
        ),
    )

    parser.add_argument(
        "command",
        nargs=argparse.REMAINDER,
    )

    args = parser.parse_args()

    run(args)


if __name__ == "__main__":
    main()
