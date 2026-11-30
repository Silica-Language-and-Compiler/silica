#!/usr/bin/env python3
# Integrate helper: run one host trial and fail it when its peak resident set size is above the
# ceiling in its <trial>.max_rss_mb marker (one integer, megabytes = MiB, 2^20 bytes).
#
# Called only by INTEGRATE_RUN_TRIAL / INTEGRATE_EXEC_TRIAL in silica_compiler.mk, and only when the
# marker exists and the trial runs on this host; see trials/README.md ("Peak memory ceiling").
#
#   run_with_rss_ceiling.py <label> <max_rss_mb file> <sout path> -- <command> [args...]
#
# <command> is the trial itself (./<trial>) or the runner that drives it
# (run_integration_exit_after_marker.py). It runs as this process's child and is reaped with
# wait4(), whose ru_maxrss is the peak of the child and of every descendant it reaped (the trial
# under the marker runner): the same number `/usr/bin/time -l` (macOS) and `/usr/bin/time -v`
# (Linux) print, read straight from the kernel instead of parsed from time's stderr, which would land
# in the .sout. Units: macOS reports bytes, Linux (and the BSDs) kilobytes.
#
# A peak above the ceiling appends one line to <sout path>, so the .sout no longer matches the
# .scout and the trial fails through the suite's normal comparison: a pass needs the right output
# AND a peak within the ceiling. Nothing is appended otherwise. One verdict line (✅ / ❌ + label,
# peak and ceiling) goes to file descriptor 7 when the caller opened it (the suite's log).
#
# Slow standard-error reader (optional): `--slow-stderr <marker file>` before the `--`, used for a trial
# that has a <trial>.slow_stderr marker (trials/README.md, "Slow standard-error reader"). The trial's
# standard error then goes into an ordinary OS pipe that this process reads slowly (at most <bytes>
# every <seconds>) for the first <throttle seconds> of the run, and at full speed afterwards and as soon
# as the trial has ended. The text is not copied anywhere: the reader counts its exact lines and, after
# the trial has ended and the pipe has reached end of file, appends one summary line per kind to
# <sout path> (the .sout), before the caller adds the exit-status line. The ceiling file may be "-" for a
# trial with a .slow_stderr marker and no .max_rss_mb marker: then there is no ceiling check (the peak is
# still logged). Without --slow-stderr nothing here changes.
#
# Hard timeout: SILICA_RSS_TRIAL_TIMEOUT_SEC (default 600). When it expires the child gets SIGTERM
# (the marker runner forwards it to the trial), then SIGKILL 5 s later; a timeout line is appended
# to <sout path>. Both delays are interval timers, not sleeps.
# With a slow reader the verdict line also names the reader's settings and what it read.
# Exit status: the child's (128 + signal number when a signal ended it), so the .sout's exit-code
# line is the one an unwrapped run writes.

import os
import signal
import sys
import threading
import time

MIB = 1024 * 1024
KILL_GRACE_SEC = 5.0
HWM_POLL_SEC = 0.002


def append(path: str, line: str) -> None:
    with open(path, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def note(line: str) -> None:
    try:
        os.write(7, (line + "\n").encode("utf-8"))
    except OSError:
        pass


def read_ceiling(path: str):
    try:
        with open(path, encoding="utf-8") as f:
            words = f.read().split()
    except OSError:
        return None
    if len(words) != 1 or not words[0].isdigit() or int(words[0]) <= 0:
        return None
    return int(words[0])


def peak_bytes(ru_maxrss: int) -> int:
    # macOS: bytes. Linux and the BSDs: kilobytes.
    return ru_maxrss if sys.platform == "darwin" else ru_maxrss * 1024


def fork_exec(argv, stderr_fd=None) -> int:
    # Returns once the child has exec'd (or failed to): the pipe's write end is close-on-exec, so
    # its EOF marks the exec. Until then the child's memory is a copy of this process's, and a
    # VmHWM sample would read this process's mark, not the trial's.
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.close(r)
        if stderr_fd is not None:
            os.dup2(stderr_fd, 2)
            os.close(stderr_fd)
        try:
            os.execvp(argv[0], argv)
        except OSError as exc:
            os.write(2, f"run_with_rss_ceiling.py: cannot run {argv[0]}: {exc}\n".encode("utf-8"))
        os._exit(127)
    os.close(w)
    while os.read(r, 1):
        pass
    os.close(r)
    return pid


def vm_hwm_bytes(pid: int) -> int:
    # The child's own high-water mark (Linux /proc). It only rises, so the last sample before the
    # child exits is its peak up to that moment. 0 once the child has gone.
    try:
        with open(f"/proc/{pid}/status", encoding="ascii") as f:
            for line in f:
                if line.startswith("VmHWM:"):
                    return int(line.split()[1]) * 1024
    except (OSError, ValueError):
        pass
    return 0


def inherited_floor_bytes() -> int:
    # Linux charges a forked child with the parent's high-water mark (this Python process, 6-8 MB),
    # so ru_maxrss never falls below what /bin/true reports when started the same way.
    pid = fork_exec(["true"])
    _pid, _status, rusage = os.wait4(pid, 0)
    return peak_bytes(rusage.ru_maxrss)


# The exact lines the slow reader counts, in the order of the summary lines it appends.
SLOW_COUNTED = (
    (b"[silica] root actor exited (no supervisor)", "root actor exit notes"),
    (b"=== Silica Actor Failure ===", "failure report begin lines"),
    (b"=== End Silica Actor Failure ===", "failure report end lines"),
)
SLOW_DEFAULT_THROTTLE_SEC = 5.0
SLOW_EOF_WAIT_SEC = 30.0


def read_slow_marker(path: str):
    # First line: "<bytes> <seconds> [<throttle seconds>]"; the rest of the file is a free-text comment.
    try:
        with open(path, encoding="utf-8") as f:
            first = f.readline().split()
        nbytes = int(first[0])
        every = float(first[1])
        throttle = float(first[2]) if len(first) > 2 else SLOW_DEFAULT_THROTTLE_SEC
        if nbytes <= 0 or every <= 0 or throttle < 0:
            return None
        return nbytes, every, throttle
    except (OSError, ValueError, IndexError):
        return None


class SlowReader(threading.Thread):
    # Reads the trial's standard error from `fd` until end of file. Takes at most `nbytes` every
    # `every` seconds while the trial runs and `throttle` seconds have not passed since `start_time`;
    # reads at full speed otherwise. Counts exact lines (SLOW_COUNTED); keeps no text.
    def __init__(self, fd, nbytes, every, throttle, start_time):
        super().__init__(daemon=True)
        self.fd = fd
        self.nbytes = nbytes
        self.every = every
        self.t_end = start_time + throttle
        self.child_gone = threading.Event()
        self.counts = [0] * len(SLOW_COUNTED)
        self.eof = False
        self.total_bytes = 0

    def count_line(self, line: bytes) -> None:
        for i, (text, _name) in enumerate(SLOW_COUNTED):
            if line == text:
                self.counts[i] += 1
                return

    def run(self) -> None:
        rest = b""
        try:
            while True:
                throttled = not self.child_gone.is_set() and time.monotonic() < self.t_end
                data = os.read(self.fd, self.nbytes if throttled else 1 << 16)
                if not data:
                    self.eof = True
                    break
                self.total_bytes += len(data)
                rest += data
                *lines, rest = rest.split(b"\n")
                for line in lines:
                    self.count_line(line)
                if throttled:
                    self.child_gone.wait(self.every)
        except OSError:
            pass
        if rest:
            self.count_line(rest)


def main() -> int:
    args = sys.argv[1:]
    slow_marker = None
    if len(args) >= 5 and args[3] == "--slow-stderr":
        if len(args) < 7 or args[5] != "--":
            args = []
        else:
            slow_marker = args[4]
            args = args[:3] + args[5:]
    if len(args) < 5 or args[3] != "--":
        sys.stderr.write(
            "usage: run_with_rss_ceiling.py <label> <max_rss_mb file or -> <sout path> [--slow-stderr <marker>] -- <command> [args...]\n"
        )
        return 2
    label, marker, sout = args[0], args[1], args[2]
    command = args[4:]
    marker_name = os.path.basename(marker)

    slow = None
    if slow_marker is not None:
        slow = read_slow_marker(slow_marker)
        if slow is None:
            msg = f"slow_stderr: {os.path.basename(slow_marker)} must start with '<bytes> <seconds> [<throttle seconds>]'; trial not run"
            append(sout, msg)
            note(f"❌ {label}: {msg}")
            return 1

    if marker == "-":
        ceiling = 0
    else:
        ceiling = read_ceiling(marker)
    if ceiling is None:
        msg = f"max_rss_mb: {marker_name} must hold one positive integer (megabytes); trial not run"
        append(sout, msg)
        note(f"❌ {label}: {msg}")
        return 1

    timeout_sec = float(os.environ.get("SILICA_RSS_TRIAL_TIMEOUT_SEC", "600"))

    linux = sys.platform.startswith("linux")
    floor = inherited_floor_bytes() if linux else 0
    if slow is not None:
        # An ordinary pipe at its default capacity: when the reader is slow the trial's writes block.
        err_r, err_w = os.pipe()
        pid = fork_exec(command, err_w)
        os.close(err_w)  # the trial (and what it starts) now holds the only write ends
        reader = SlowReader(err_r, slow[0], slow[1], slow[2], time.monotonic())
        reader.start()
    else:
        pid = fork_exec(command)

    timed_out = [False]

    def on_alarm(signum, frame):
        if not timed_out[0]:
            timed_out[0] = True
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            signal.setitimer(signal.ITIMER_REAL, KILL_GRACE_SEC)
        else:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass

    signal.signal(signal.SIGALRM, on_alarm)
    signal.setitimer(signal.ITIMER_REAL, timeout_sec)
    # wait4 is retried after the handler runs (PEP 475), so the alarm only sends signals.
    # On Linux the child is polled for its own VmHWM (see inherited_floor_bytes).
    hwm = 0
    if linux:
        while True:
            hwm = max(hwm, vm_hwm_bytes(pid))
            _pid, status, rusage = os.wait4(pid, os.WNOHANG)
            if _pid == pid:
                break
            time.sleep(HWM_POLL_SEC)
    else:
        _pid, status, rusage = os.wait4(pid, 0)
    signal.setitimer(signal.ITIMER_REAL, 0)

    if slow is not None:
        # The trial is gone: stop throttling and let the reader reach end of file. A descendant that
        # outlived it and still holds the pipe would keep end of file away, so the wait is bounded.
        reader.child_gone.set()
        reader.join(SLOW_EOF_WAIT_SEC)
        for i, (_text, name) in enumerate(SLOW_COUNTED):
            append(sout, f"stderr {name}: {reader.counts[i]}")
        if not reader.eof:
            append(sout, f"stderr reader: end of file not reached {SLOW_EOF_WAIT_SEC:g} s after the trial ended")

    if os.WIFEXITED(status):
        code = os.WEXITSTATUS(status)
    elif os.WIFSIGNALED(status):
        code = 128 + os.WTERMSIG(status)
    else:
        code = 1

    peak = peak_bytes(rusage.ru_maxrss)
    if linux and peak <= floor and hwm > 0:
        peak = hwm  # ru_maxrss is only the inherited floor; the child's own mark is the answer
    peak_mb = peak / MIB
    if timed_out[0]:
        msg = f"max_rss_mb: hard timeout: the run was stopped after {timeout_sec:g} s (peak resident set size {peak_mb:.1f} MB so far)"
        append(sout, msg)
        note(f"❌ {label}: {msg}")
    elif ceiling and peak > ceiling * MIB:
        msg = f"max_rss_mb: peak resident set size {peak_mb:.1f} MB exceeds the ceiling of {ceiling} MB ({marker_name})"
        append(sout, msg)
        note(f"❌ {label}: {msg}")
    elif ceiling:
        note(f"✅ {label} peak resident set size {peak_mb:.1f} MB is within the ceiling of {ceiling} MB")
    else:
        note(f"✅ {label} peak resident set size {peak_mb:.1f} MB (no ceiling)")
    return code


if __name__ == "__main__":
    raise SystemExit(main())
