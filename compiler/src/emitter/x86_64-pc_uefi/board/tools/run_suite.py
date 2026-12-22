#!/usr/bin/env python3
"""run_suite.py: run a trial suite (or single trials) on x86_64-pc_uefi under QEMU, as `make integrate` runs it.

    python3 -I run_suite.py <suite-dir | trial.silica>... [--smp N] [--timeout S] [--keep]

For each <stem>.silica with a <stem>.scout (or <stem>.scout.multiset) next to it:

  1. compile it with $SILICA_COMPILER (default: the x86_64-pc_uefi compiler built from this tree, else the
     linux_x86_64 one), under its own name
     (the module's name, which its symbols carry);
  2. link it into a UEFI image (build_image.sh) and boot it under QEMU q35 with OVMF and KVM: COM1 (standard
     output) is read live, COM2 (standard error) goes to a file;
  3. for a trial with <stem>.wait_for_exit (first word: the marker, second: how many times, default "done" 1), send
     "exit\\n" on COM1 once the marker has been printed that many times, as run_integration_exit_after_marker.py
     does on a host;
  4. compare. The program's output is the console text between \\x02SILICA:START\\x03 and \\x02SILICA:EXIT:<n>\\x03,
     then n on a line of its own. It is compared with standard error left out and with it appended (the
     repository's trials put fatal reports in their .scout), each through trials/normalize_fatal_reports.awk;
     either one matching is a pass. A <stem>.scout.multiset next to the .scout is a marker: the lines are compared in any order.

Prints "ok   <stem>" or "FAIL <stem>" per trial, then a summary; exits 1 when any trial failed.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

TOOLS = pathlib.Path(__file__).resolve().parent
REPO = TOOLS.parents[5]
NORMALIZER = REPO / "trials" / "normalize_fatal_reports.awk"
OVMF_CODE = os.environ.get("OVMF_CODE", "/usr/share/OVMF/OVMF_CODE_4M.fd")
OVMF_VARS = os.environ.get("OVMF_VARS", "/usr/share/OVMF/OVMF_VARS_4M.fd")
START = b"\x02SILICA:START\x03"
EXIT_RE = re.compile(rb"\x02SILICA:EXIT:(-?\d+)\x03")


def net_args(trial):
    """QEMU's network for a trial: none, or what <trial>.qemu_net names (user, or tap:<interface>), a modern
    virtio-net without an option ROM, as run_in_qemu.sh's QEMU_NET."""
    f = trial.with_suffix(".qemu_net")
    kind = f.read_text().strip() if f.exists() else "none"
    dev = ["-device", "virtio-net-pci,disable-legacy=on,netdev=n0,mac=52:54:00:5a:00:01,romfile="]
    if kind == "user":
        return ["-netdev", "user,id=n0"] + dev
    if kind.startswith("tap:"):
        return ["-netdev", "tap,id=n0,ifname=%s,script=no,downscript=no" % kind[4:]] + dev
    return ["-net", "none"]


def normalize(text):
    if not NORMALIZER.exists():
        return text
    out = subprocess.run(["awk", "-f", str(NORMALIZER)], input=text.encode(), capture_output=True)
    return out.stdout.decode("utf-8", "replace")


def lines_of(text):
    return [l.rstrip() for l in text.replace("\r", "").split("\n") if l.strip() != ""]


def run_one(trial, smp, timeout, keep):
    stem = trial.stem
    scout = trial.with_suffix(".scout")
    unordered = pathlib.Path(str(scout) + ".multiset").exists()   # a marker: compare .scout in any order
    expected_file = scout
    if not expected_file.exists():
        return None, "no .scout"
    work = pathlib.Path(tempfile.mkdtemp(prefix="pcuefi_"))
    try:
        proj = work / stem
        proj.mkdir()
        shutil.copy(trial, proj / trial.name)                  # its own name: the module, and its symbols
        env = dict(os.environ, SILICA_SKIP_UPDATE_CHECK="1", SILICA_SKIP_CLI_UPDATE="1")
        env["PATH"] = os.path.expanduser("~/.silica/bin") + os.pathsep + env.get("PATH", "")   # the silica CLI, when the shell's PATH lacks it
        own = REPO / "compiler" / "build" / "x86_64-pc_uefi" / "silica-compiler"   # this target's, once built
        env.setdefault("SILICA_COMPILER", str(own if own.exists() else REPO / "compiler" / "build" / "linux_x86_64" / "silica-compiler"))
        b = subprocess.run([shutil.which("silica", path=env["PATH"]) or "silica", "build", str(proj / trial.name)], capture_output=True, env=env)
        if b.returncode != 0:
            # `silica build` ends with a hosted Linux link, which fails on what only this pack provides (the
            # device check, for one); the image is built from the objects, so only a compile failure counts.
            log = b.stdout.decode() + b.stderr.decode()
            objs = list((proj / ".silica-build" / stem).glob("*.o"))
            if not ("linking failed" in log and objs):
                return False, "compile failed:\n" + b.stdout.decode()[-1500:] + b.stderr.decode()[-500:]
        efi = work / (stem + ".efi")
        i = subprocess.run([str(TOOLS / "build_image.sh"), str(proj / ".silica-build" / stem), str(efi)], capture_output=True)
        if i.returncode != 0:
            return False, "image failed:\n" + i.stdout.decode()[-1500:] + i.stderr.decode()[-1500:]
        esp = work / "esp" / "EFI" / "BOOT"
        esp.mkdir(parents=True)
        shutil.copy(efi, esp / "BOOTX64.EFI")
        shutil.copy(OVMF_VARS, work / "vars.fd")
        stderr_file = work / "stderr"
        accel = os.environ.get("QEMU_ACCEL", "kvm")
        cmd = ["qemu-system-x86_64", "-machine", "q35", "-accel", accel, "-cpu", "host" if accel == "kvm" else "max",
               "-m", "512", "-smp", str(smp), "-display", "none", "-serial", "stdio",
               "-serial", "file:" + str(stderr_file), "-monitor", "none", *net_args(trial), "-no-reboot",
               "-drive", "if=pflash,format=raw,readonly=on,file=" + OVMF_CODE,
               "-drive", "if=pflash,format=raw,file=" + str(work / "vars.fd"),
               "-drive", "format=raw,file=fat:rw:" + str(work / "esp"),
               "-device", "isa-debug-exit,iobase=0xf4,iosize=0x04"]
        marker, count = None, 0
        wfe = trial.with_suffix(".wait_for_exit")
        if wfe.exists():
            words = wfe.read_text().split()
            marker = (words[0] if words else "done").encode()
            count = int(words[1]) if len(words) > 1 else 1
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        os.set_blocking(p.stdout.fileno(), False)
        console = b""
        sent = False
        deadline = time.time() + timeout
        while True:
            try:
                chunk = p.stdout.read()
            except BlockingIOError:
                chunk = None
            if chunk:
                console += chunk
            if marker is not None and not sent:
                s = console.find(START)
                if s >= 0 and console[s:].count(marker) >= count:
                    time.sleep(0.2)
                    p.stdin.write(b"exit\n")
                    p.stdin.flush()
                    sent = True
            if p.poll() is not None:
                rest = p.stdout.read() or b""
                console += rest
                break
            if time.time() > deadline:
                p.kill()
                p.wait()
                return False, "timed out after %ds\n%s" % (timeout, console[-2000:].decode("utf-8", "replace"))
            time.sleep(0.02)
        s = console.find(START)
        m = EXIT_RE.search(console)
        if s < 0 or not m:
            return False, "no start or exit marker:\n" + console[-2000:].decode("utf-8", "replace")
        out = console[s + len(START):m.start()].replace(b"\r", b"").decode("utf-8", "replace")
        status = m.group(1).decode()
        err = b""
        if stderr_file.exists():
            raw = stderr_file.read_bytes()
            e = raw.find(START)
            err = raw[e + len(START):] if e >= 0 else b""
        err_text = err.replace(b"\r", b"").decode("utf-8", "replace")
        expected = expected_file.read_text()
        # A suite with its own comparison script compares as the suite does (it may fold more than the
        # fatal-report normalizer: symbol prefixes, banners): standard output and error together.
        script = trial.parent / ("compare_scout_multiset.sh" if unordered else "compare_scout_normalized.sh")
        if script.exists():
            got_file = work / "got"
            got_file.write_text(out + "\n" + err_text + "\n" + status + "\n")
            c = subprocess.run(["bash", str(script), str(got_file), str(expected_file)], capture_output=True)
            if c.returncode == 0:
                return True, ""
        tries = []
        for got in (out + "\n" + status + "\n", out + "\n" + err_text + "\n" + status + "\n"):
            g = lines_of(normalize(got))
            e = lines_of(normalize(expected))
            if unordered:
                ok = sorted(g) == sorted(e)
            else:
                ok = g == e
            tries.append(g)
            if ok:
                return True, ""
        return False, "--- expected\n%s\n--- got\n%s\n--- standard error\n%s" % (
            expected.rstrip(), "\n".join(tries[0]), err_text[-1500:])
    finally:
        if not keep:
            shutil.rmtree(work, ignore_errors=True)


def main():
    args = sys.argv[1:]
    smp, timeout, keep = 2, 120, False
    paths = []
    i = 0
    while i < len(args):
        if args[i] == "--smp":
            smp = int(args[i + 1]); i += 2
        elif args[i] == "--timeout":
            timeout = int(args[i + 1]); i += 2
        elif args[i] == "--keep":
            keep = True; i += 1
        else:
            paths.append(pathlib.Path(args[i]).resolve()); i += 1
    trials = []
    for p in paths:
        trials += sorted(p.glob("*.silica")) if p.is_dir() else [p]
    passed, failed, skipped = [], [], []
    for t in trials:
        ok, why = run_one(t, smp, timeout, keep)
        if ok is None:
            skipped.append(t.stem)
            continue
        if ok:
            passed.append(t.stem)
            print("ok   " + t.stem, flush=True)
        else:
            failed.append(t.stem)
            print("FAIL " + t.stem, flush=True)
            print("     " + why.replace("\n", "\n     "), flush=True)
    print("%d passed, %d failed, %d without a .scout" % (len(passed), len(failed), len(skipped)))
    sys.exit(1 if failed else 0)


main()
