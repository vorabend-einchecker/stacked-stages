#!/usr/bin/env python3
"""Power-loss test of the root commit (checkpoint and fold).

A virtual machine runs on a disk that is served by this program (NBD). All
writes and flushes are recorded. From one recorded run, disk images are made
for many points in time, as if the power had failed there: everything up to
the last flush is on the disk; of the writes after it, all, none or a random
part. Each image is booted, and the state of the system is checked.

  powerloss.py <build dir> [--fs f2fs|ext4] [--cuts N] [--jobs N] [--seed N]

<build dir> is the result of build.sh. Needs qemu-system-x86_64,
mkfs/fsck of the file system (f2fs: also sload.f2fs) and root. See
test/power/README.rst.

SPDX-License-Identifier: GPL-2.0-only
"""
import argparse
import concurrent.futures
import hashlib
import os
import random
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

WRITE, FLUSH, ZERO, MARK = range(4)


class Disk(threading.Thread):
    """NBD server for one connection. Records in self.log, if wanted."""

    def __init__(self, data, path, record):
        super().__init__(daemon=True)
        self.data, self.log, self.record = data, [], record
        self.srv = socket.socket(socket.AF_UNIX)
        self.srv.bind(path)
        self.srv.listen(1)

    def recv(self, n):
        buf = bytearray()
        while len(buf) < n:
            part = self.conn.recv(n - len(buf))
            if not part:
                raise EOFError
            buf += part
        return bytes(buf)

    def run(self):
        self.conn, _ = self.srv.accept()
        try:
            self.handshake()
            self.serve()
        except (EOFError, ConnectionError):
            pass

    def handshake(self):
        # Flags: has flags, flush, FUA, write zeroes.
        flags = 1 | 4 | 8 | 64
        self.conn.sendall(b"NBDMAGICIHAVEOPT" + struct.pack(">H", 3))
        self.recv(4)
        while True:
            _, opt, length = struct.unpack(">8sII", self.recv(16))
            self.recv(length)
            reply = struct.pack(">QI", 0x3E889045565A9, opt)
            if opt == 1:
                self.conn.sendall(struct.pack(">QH", len(self.data), flags))
                return
            if opt in (6, 7):
                info = struct.pack(">HQH", 0, len(self.data), flags)
                self.conn.sendall(reply + struct.pack(">II", 3, len(info)) + info)
                self.conn.sendall(reply + struct.pack(">II", 1, 0))
                if opt == 7:
                    return
            else:
                self.conn.sendall(reply + struct.pack(">II", 0x80000001, 0))

    def serve(self):
        while True:
            _, cflags, cmd, handle, off, length = struct.unpack(
                ">IHHQQI", self.recv(28))
            out = b""
            if cmd == 0:
                out = bytes(self.data[off:off + length])
            elif cmd in (1, 6):
                buf = self.recv(length) if cmd == 1 else None
                self.data[off:off + length] = buf or bytes(length)
                if self.record:
                    fua = bool(cflags & 1)
                    self.log.append((WRITE, off, buf, fua) if buf is not None
                                    else (ZERO, off, length, fua))
            elif cmd == 2:
                return
            elif cmd == 3 and self.record:
                self.log.append((FLUSH,))
            self.conn.sendall(struct.pack(">IIQ", 0x67446698, 0, handle) + out)


def boot(args, data, do, record=False, log_name=None):
    """Boots the disk; returns (reports "PW ...", log, console)."""
    tmp = tempfile.mkdtemp(prefix="pw.")
    disk = Disk(data, tmp + "/nbd", record)
    disk.start()
    accel = ["-accel", "kvm"] if os.access("/dev/kvm", os.W_OK) else []
    cmd = ["qemu-system-x86_64", *accel, "-M", "q35", "-cpu", "max", "-m", "320",
           "-nographic", "-no-user-config", "-nic", "none", "-no-reboot",
           "-kernel", args.build + "/vmlinuz", "-initrd", args.build + "/initrd",
           "-drive", f"file=nbd+unix:///?socket={tmp}/nbd,format=raw,if=virtio",
           "-append", "console=ttyS0 quiet panic=-1 stst.init=/testinit "
           + ("" if "stst.root=" in args.append else "stst.root=store=plain ")
           + f"pwfs={args.fs} pwdo={do} " + args.append]
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    timer = threading.Timer(args.timeout, proc.kill)
    timer.start()
    console = []
    for raw in proc.stdout:
        line = re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]|\r", "", raw.decode(errors="replace")).rstrip()
        console.append(line)
        if record:
            disk.log.append((MARK, line))
    proc.wait()
    timer.cancel()
    disk.join(5)
    shutil.rmtree(tmp)
    if log_name:
        with open(log_name, "w") as f:
            f.write("\n".join(console) + "\n")
    rep = [m.group(1) for m in (re.search(r"PW (.*)", c) for c in console) if m]
    return rep, disk.log, console


def field(rep, name):
    for line in rep:
        if line.startswith(name + " "):
            return line[len(name) + 1:]
    return None


def crash_image(base, log, cut, kind, seed):
    """The disk if the power fails after log[:cut]."""
    img = bytearray(base)
    last = max((i for i in range(cut) if log[i][0] == FLUSH), default=-1)
    rnd = random.Random(seed)
    for i in range(cut):
        entry = log[i]
        if entry[0] not in (WRITE, ZERO):
            continue
        durable = i < last or entry[3]
        if not durable:
            if kind == "none" or (kind == "random" and rnd.random() < 0.5):
                continue
        data = entry[2] if entry[0] == WRITE else bytes(entry[2])
        img[entry[1]:entry[1] + len(data)] = data
    return img


def mkfs(args):
    img = args.build + f"/base.{args.fs}"
    with open(img, "wb") as f:
        f.truncate(args.size << 20)
    root = args.build + "/root"
    if args.fs == "f2fs":
        cmds = [["mkfs.f2fs", "-q", "-f", img], ["sload.f2fs", "-P", "-f", root, img]]
    else:
        cmds = [["mkfs.ext4", "-q", "-F", "-d", root, img]]
    for cmd in cmds:
        # sload.f2fs returns an exit code != 0 after harmless repairs, too;
        # the first boot shows whether the result is usable.
        subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    with open(img, "rb") as f:
        return f.read()


def fsck(args, img):
    """Read-only check. Returns a short description of errors, or ''."""
    with tempfile.NamedTemporaryFile(prefix="pw.") as f:
        f.write(img)
        f.flush()
        if args.fs == "f2fs":
            res = subprocess.run(["fsck.f2fs", "--dry-run", "-f", f.name],
                                 capture_output=True, text=True, check=False)
            bad = [x for x in res.stdout.splitlines()
                   if "[Fail]" in x or "[ASSERT]" in x]
            return bad[0].strip() if bad else ""
        res = subprocess.run(["e2fsck", "-f", "-n", f.name],
                             capture_output=True, text=True, check=False)
        return "" if res.returncode == 0 else f"e2fsck: {res.returncode}"


def check(args, name, base, log, cut, kind, states, checkpoint):
    """One power failure: boot twice and check. Returns (name, errors, info)."""
    old, new = states
    img = crash_image(base, log, cut, kind, args.seed + cut)
    errors, info = [], []
    for round_ in (1, 2):
        rep, _, console = boot(args, img, "verify")
        visible, lower = field(rep, "visible"), field(rep, "lower")
        good = (old, new) if checkpoint else (new,)
        if "done" not in rep:
            errors.append(f"boot {round_}: no result")
        elif visible not in good:
            errors.append(f"boot {round_}: wrong state visible")
        elif visible != lower or field(rep, "pending"):
            errors.append(f"boot {round_}: root file system not folded")
        if "stack yes" not in rep and "done" in rep:
            errors.append(f"boot {round_}: no root stack")
        if round_ == 1:
            info.append("old" if visible == old else "new" if visible == new else "?")
        if errors:
            with open(f"{args.build}/{name}.log", "w") as f:
                f.write("\n".join(console) + "\n")
            break
    bad = fsck(args, img)
    if bad:
        errors.append("fsck: " + bad)
    return name, errors, " ".join(info)


def points(log, start, end, count, rnd):
    """Cut points: around flushes and renames, and evenly distributed."""
    ops = [i for i in range(start, end) if log[i][0] != MARK]
    if len(ops) <= count:
        return ops
    step = len(ops) / count
    return sorted({ops[min(len(ops) - 1, int(i * step + rnd.random() * step))]
                   for i in range(count)})


def mark(log, text, default=None):
    for i, entry in enumerate(log):
        if entry[0] == MARK and text in entry[1]:
            return i
    if default is None:
        sys.exit(f"not found in the recorded run: {text}")
    return default


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("build")
    ap.add_argument("--fs", choices=("f2fs", "ext4"), default="f2fs")
    ap.add_argument("--size", type=int, default=128, help="MiB")
    ap.add_argument("--cuts", type=int, default=20, help="points in time per phase")
    ap.add_argument("--phase", choices=("checkpoint", "fold"), help="only this phase")
    ap.add_argument("--no-flush", action="store_true",
                    help="default write-back of the kernel instead of an early one")
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--timeout", type=int, default=180)
    ap.add_argument("--append", default="", help="kernel command line")
    args = ap.parse_args()
    if not args.no_flush:
        args.append += " pwflush=1"
    args.build = os.path.abspath(args.build)
    rnd = random.Random(args.seed)

    base = mkfs(args)
    disk = bytearray(base)
    rep, log1, _ = boot(args, disk, "change", True, args.build + "/change.log")
    old, new = field(rep, "before"), field(rep, "after")
    if not old or not new or "checkpoint 0" not in rep:
        sys.exit("recorded run failed, see change.log")
    middle = bytes(disk)
    rep, log2, _ = boot(args, disk, "verify", True, args.build + "/fold.log")
    if field(rep, "visible") != new or field(rep, "lower") != new:
        sys.exit("fold without power failure failed, see fold.log")
    print(f"{args.fs}: old {old}, new {new}; fsck after the fold: "
          f"{fsck(args, disk) or 'clean'}", flush=True)

    jobs, seen = [], set()
    phases = (("checkpoint", base, log1, "PW checkpoint start", "PW done", True),
              ("fold", middle, log2, "Folding pending", "Assembling root", False))
    for phase, image, log, first, last, is_cp in phases:
        if args.phase not in (None, phase):
            continue
        start, end = mark(log, first), mark(log, last)
        writes = sum(1 for e in log[start:end] if e[0] in (WRITE, ZERO))
        flushes = sum(1 for e in log[start:end] if e[0] == FLUSH)
        print(f"{phase}: {writes} writes, {flushes} flushes recorded", flush=True)
        for cut in points(log, start, end, args.cuts, rnd):
            for kind in ("all", "none", "random"):
                # Right after a flush, all three are the same.
                digest = hashlib.sha256(
                    crash_image(image, log, cut, kind, args.seed + cut)).digest()
                if (phase, digest) in seen:
                    continue
                seen.add((phase, digest))
                jobs.append((f"{args.fs}-{phase}-{cut}-{kind}", image, log, cut,
                             kind, (old, new), is_cp))

    failed, t0, stats = 0, time.time(), {}
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        for res in pool.map(lambda j: check(args, *j), jobs):
            name, errors, info = res
            key = (name.split("-")[1], info)
            stats[key] = stats.get(key, 0) + 1
            if errors:
                failed += 1
                print(f"FAIL {name}: {'; '.join(errors)}", flush=True)
    for (phase, info), n in sorted(stats.items()):
        print(f"{phase}: {n} power failures, then state: {info}")
    print(f"{len(jobs)} power failures, {failed} failed, {time.time() - t0:.0f} s")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
