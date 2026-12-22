#!/usr/bin/env python3
"""run_on_board.py: run an x86_64-pc_uefi image under QEMU/KVM for the trial harness (trials/targets/board_suite.sh).

    run_on_board.py [--port P] [--timeout S] [--out FILE]
                    [--send TEXT [--send-delay S] [--send-marker M [--send-marker-count N]]] image.efi
    run_on_board.py --probe [--port P] [--expect-mac MAC]
    run_on_board.py --list-ports

The interface, console protocol and exit statuses are the board runners' (ESP32-S3_raw, STM32-L476RG_raw), so
the harness drives this target as it drives a board. There is no physical board: a PC running raw is reached
through QEMU's q35 machine with OVMF, as board/tools/run_in_qemu.sh boots it. The "port" is that virtual
machine; --port and --expect-mac are accepted and ignored.

The run: the image boots as EFI/BOOT/BOOTX64.EFI from a virtual FAT disk. COM1 (the program's standard output
and console input) and COM2 (its standard error) share one QEMU console, multiplexed onto this runner's pipes, so
their bytes come in the order the program wrote them, as a board's single console and a host's 2>&1 give them.
The program's output is that console from the start marker \\x02SILICA:START\\x03 (written on both ports; the
second is dropped) to the exit marker \\x02SILICA:EXIT:<n>\\x03, then n on a line of its own. --send writes TEXT (escapes \\n, \\r, \\t) to COM1 --send-delay seconds after the start
marker, or, with --send-marker, after the marker has been printed --send-marker-count times and then 1.5 s of
quiet, as the board runners do.

--probe checks that QEMU, KVM and OVMF are usable and prints "qemu x86_64-pc_uefi <accel>". --list-ports prints
the one virtual port, "qemu".

Exit status: 0 a start and exit marker were seen; 3 no exit marker before the timeout (the raw console goes to
standard error); 4 the emulator is unavailable (no QEMU, no OVMF, QEMU ended before the start marker); 2 usage.

Environment: QEMU_ACCEL (default kvm; tcg without /dev/kvm access), QEMU_SMP (default 2), OVMF_CODE and OVMF_VARS
(default Ubuntu's OVMF_CODE_4M.fd and OVMF_VARS_4M.fd). Standard library only.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

START = b"\x02SILICA:START\x03"
EXIT_RE = re.compile(rb"\x02SILICA:EXIT:(-?\d+)\x03")
EXIT_OK, EXIT_USAGE, EXIT_TIMEOUT, EXIT_BOARD = 0, 2, 3, 4
OVMF_CODE = os.environ.get("OVMF_CODE", "/usr/share/OVMF/OVMF_CODE_4M.fd")
OVMF_VARS = os.environ.get("OVMF_VARS", "/usr/share/OVMF/OVMF_VARS_4M.fd")
QUIET_AFTER_MARKER = 1.5
MUX_TO_COM1 = b"\x01c"


class Unavailable(Exception):
    pass


def accel():
    a = os.environ.get("QEMU_ACCEL")
    if a:
        return a
    return "kvm" if os.access("/dev/kvm", os.R_OK | os.W_OK) else "tcg"


def check():
    if not shutil.which("qemu-system-x86_64"):
        raise Unavailable("qemu-system-x86_64 not found (Ubuntu: apt install qemu-system-x86)")
    for f in (OVMF_CODE, OVMF_VARS):
        if not os.path.exists(f):
            raise Unavailable("OVMF firmware %s not found (Ubuntu: apt install ovmf)" % f)
    if os.environ.get("QEMU_ACCEL", "kvm") == "kvm" and not os.access("/dev/kvm", os.R_OK | os.W_OK):
        raise Unavailable("/dev/kvm is not usable by this user (add it to group kvm, or set QEMU_ACCEL=tcg)")


def unescape(text):
    return text.replace("\\n", "\n").replace("\\r", "\r").replace("\\t", "\t").encode()


def run(image, timeout, send=None, send_delay=1.0, send_marker=None, send_count=1):
    check()
    work = tempfile.mkdtemp(prefix="pcuefi_run_")
    try:
        boot = os.path.join(work, "esp", "EFI", "BOOT")
        os.makedirs(boot)
        shutil.copy(image, os.path.join(boot, "BOOTX64.EFI"))
        shutil.copy(OVMF_VARS, os.path.join(work, "vars.fd"))
        a = accel()
        # One console for both ports: QEMU's multiplexer passes the guest's bytes on in the order the guest
        # writes them, whichever port each goes to.
        cmd = ["qemu-system-x86_64", "-machine", "q35", "-accel", a, "-cpu", "host" if a == "kvm" else "max",
               "-m", "512", "-smp", os.environ.get("QEMU_SMP", "2"), "-display", "none",
               "-chardev", "stdio,id=con,mux=on,signal=off", "-serial", "chardev:con", "-serial", "chardev:con",
               "-monitor", "none", "-net", "none", "-no-reboot",
               "-drive", "if=pflash,format=raw,readonly=on,file=" + OVMF_CODE,
               "-drive", "if=pflash,format=raw,file=" + os.path.join(work, "vars.fd"),
               "-drive", "format=raw,file=fat:rw:" + os.path.join(work, "esp"),
               "-device", "isa-debug-exit,iobase=0xf4,iosize=0x04"]
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             start_new_session=True)
        os.set_blocking(p.stdout.fileno(), False)
        console, sent, started_at, marker_seen_at = b"", send is None, None, None
        deadline = time.time() + timeout
        try:
            while True:
                try:
                    chunk = p.stdout.read()
                except BlockingIOError:
                    chunk = None
                if chunk:
                    console += chunk
                    if marker_seen_at is not None:
                        marker_seen_at = time.time()          # the quiet period starts again
                s = console.find(START)
                if s >= 0 and started_at is None:
                    started_at = time.time()
                if not sent and started_at is not None:
                    if send_marker is not None:
                        if marker_seen_at is None and console[s:].count(send_marker) >= send_count:
                            marker_seen_at = time.time()
                        due = marker_seen_at is not None and time.time() - marker_seen_at >= QUIET_AFTER_MARKER
                    else:
                        due = time.time() - started_at >= send_delay
                    if due:
                        # The multiplexer gives input to the port that has the focus, the last one attached
                        # (COM2); Ctrl-A c moves it on, to COM1, the console input the program reads.
                        p.stdin.write(MUX_TO_COM1 + send)
                        p.stdin.flush()
                        sent = True
                if EXIT_RE.search(console) or p.poll() is not None:
                    try:
                        p.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        p.kill()
                        p.wait()
                    try:
                        console += p.stdout.read() or b""
                    except (BlockingIOError, ValueError):
                        pass
                    break
                if time.time() > deadline:
                    return None, None, console
                time.sleep(0.01)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
        s = console.find(START)
        if s < 0:
            raise Unavailable("QEMU ended before the start marker (status %s): %s" % (
                p.returncode, console[-400:].decode("utf-8", "replace").strip()))
        m = EXIT_RE.search(console, s)
        if not m:
            return None, None, console
        out = console[s + len(START):m.start()].replace(START, b"")   # COM2's own start marker
        return out.replace(b"\r", b""), m.group(1).decode(), console
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description="Run an x86_64-pc_uefi image under QEMU for the trial harness.")
    ap.add_argument("--port")
    ap.add_argument("--timeout", type=float, default=60.0)
    ap.add_argument("--out")
    ap.add_argument("--send")
    ap.add_argument("--send-delay", type=float, default=1.0)
    ap.add_argument("--send-marker")
    ap.add_argument("--send-marker-count", type=int, default=1)
    ap.add_argument("--probe", action="store_true")
    ap.add_argument("--list-ports", action="store_true")
    ap.add_argument("--expect-mac")
    ap.add_argument("image", nargs="?")
    a = ap.parse_args()
    if a.list_ports:
        print("qemu")
        return EXIT_OK
    try:
        if a.probe:
            check()
            print("qemu x86_64-pc_uefi %s" % accel())
            return EXIT_OK
        if not a.image:
            ap.print_usage(sys.stderr)
            return EXIT_USAGE
        send = unescape(a.send) if a.send is not None else None
        marker = a.send_marker.encode() if a.send_marker else None
        out, status, raw = run(a.image, a.timeout, send, a.send_delay, marker, a.send_marker_count)
    except Unavailable as e:
        sys.stderr.write("run_on_board: %s\n" % e)
        return EXIT_BOARD
    if out is None:
        sys.stderr.write("run_on_board: no exit marker within %.0fs; raw console:\n" % a.timeout)
        sys.stderr.write(raw[-4000:].decode("utf-8", "replace") + "\n")
        return EXIT_TIMEOUT
    text = out + status.encode() + b"\n"
    if a.out:
        with open(a.out, "wb") as f:
            f.write(text)
    else:
        sys.stdout.buffer.write(text)
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main())
