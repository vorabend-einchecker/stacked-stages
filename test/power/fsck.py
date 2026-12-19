#!/usr/bin/env python3
"""Test of the file system check before the root stack is built.

Boots damaged disks in the virtual machine of the power-loss test.

  fsck.py <build dir> [--fs f2fs|ext4]

SPDX-License-Identifier: GPL-2.0-only
"""
import argparse
import os
import struct
import subprocess
import sys
import tempfile

import powerloss as pl


def damage(args, img):
    """Wrong link count of /data/d4/f4. The kernel does not notice it, and
    fsck repairs it without questions."""
    if args.fs == "ext4":
        with tempfile.NamedTemporaryFile(prefix="pw.") as f:
            f.write(img)
            f.flush()
            subprocess.run(["debugfs", "-w", "-R",
                            "set_inode_field /data/d4/f4 links_count 5", f.name],
                           capture_output=True, check=True)
            with open(f.name, "rb") as g:
                return bytearray(g.read())
    # f2fs: the inode block has the link count at 12, the size at 16, the
    # length of the name at 88 and the name at 92.
    size = os.path.getsize(args.build + "/root/data/d4/f4")
    found = 0
    for off in range(0, len(img), 4096):
        if (img[off + 88:off + 94] == b"\x02\0\0\0f4" and
                struct.unpack_from("<Q", img, off + 16)[0] == size):
            struct.pack_into("<I", img, off + 12, 5)
            found += 1
    if found != 1:
        sys.exit(f"inode of /data/d4/f4 found {found} times")
    return img


def stub(args, code):
    """Root file system whose fsck always ends with <code>."""
    path = f"{args.build}/root/usr/sbin/fsck.f2fs" if args.fs == "f2fs" \
        else f"{args.build}/root/sbin/fsck.ext4"
    if not os.path.lexists(path):
        path = f"{args.build}/root/usr/sbin/fsck.{args.fs}"
    os.rename(path, path + ".real")
    try:
        with open(path, "w") as f:
            f.write(f"#!/bin/sh\necho 'stub: not repaired'\nexit {code}\n")
        os.chmod(path, 0o755)
        return bytearray(pl.mkfs(args))
    finally:
        os.remove(path)
        os.rename(path + ".real", path)


class Test:
    def __init__(self, args):
        self.args, self.failed = args, 0

    def boot(self, name, img, do, append=""):
        old = self.args.append
        self.args.append = old + " " + append
        rep, _, con = pl.boot(self.args, img, do,
                              log_name=f"{self.args.build}/{self.args.fs}-{name}.log")
        self.args.append = old
        return rep, con

    def check(self, name, rep, con, want, absent=()):
        missing = [w for w in want if w not in rep and not any(w in c for c in con)]
        extra = [w for w in absent if w in rep or any(w in c for c in con)]
        if missing or extra:
            self.failed += 1
            print(f"FAIL {name}: missing {missing}, unexpected {extra}")
        else:
            print(f"ok   {name}", flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n", maxsplit=1)[0])
    ap.add_argument("build")
    ap.add_argument("--fs", choices=("f2fs", "ext4"), default="f2fs")
    ap.add_argument("--timeout", type=int, default=180)
    args = ap.parse_args()
    args.build, args.size, args.append = os.path.abspath(args.build), 128, ""
    t = Test(args)
    base = pl.mkfs(args)

    rep, con = t.boot("clean", bytearray(base), "verify")
    t.check("clean file system", rep, con, ["stack yes", "fsck clean", "service 0", "done"],
            ["forcefsck stack"])

    # Forced check on the kernel command line.
    img = damage(args, bytearray(base))
    rep, con = t.boot("repair", img, "verify", "forcefsck")
    if args.fs == "ext4":
        t.check("repair, reboot", rep, con, ["checking again before the reboot", "rebooting"],
                ["init verify"])
        rep, con = t.boot("repair2", img, "verify", "forcefsck")
        t.check("repair, after the reboot", rep, con,
                ["stack yes", "fsck clean", "links 1", "done"])
    else:
        t.check("repair without reboot", rep, con,
                ["stack yes", "fsck repaired", "service 0", "links 1", "done"], ["rebooting"])

    # /forcefsck created in the running system, without a commit.
    img = damage(args, bytearray(base))
    rep, con = t.boot("request", img, "request", "stst.root=store=plain,commit=manual")
    t.check("request", rep, con, ["fsck clean", "links 5", "checkpoint 0",
                                  "requested /.stst-mnt/lower/forcefsck"])
    rep, con = t.boot("requested", img, "verify")
    if args.fs == "ext4":
        t.check("requested, reboot", rep, con, ["rebooting"], ["init verify"])
        rep, con = t.boot("requested2", img, "verify")
    t.check("requested check", rep, con, ["forced)", "links 1", "forcefsck stack", "done"],
            ["forcefsck lower"])
    rep, con = t.boot("requested3", img, "verify")
    t.check("request is gone", rep, con, ["fsck clean", "done"], ["forced)", "forcefsck stack"])

    # Not repairable, with a pending checkpoint: no fold, the stack comes
    # up with the delta, nothing writes to the file system.
    img = stub(args, 4)
    rep, con = t.boot("errormode1", img, "change", "stst.root=store=plain,fsck=off")
    new = pl.field(rep, "after")
    t.check("fsck=off", rep, con, ["fsck off", "checkpoint 0"], ["stub:"])
    before = bytes(img)
    rep, con = t.boot("errormode2", img, "verify")
    t.check("error mode", rep, con,
            ["stack yes", "fsck failed", "service 1", f"visible {new}",
             "pending .stst-delta.00001", "done"], ["Folding pending"])
    rep, con = t.boot("errormode3", img, "change")
    t.check("error mode, no checkpoint", rep, con,
            ["fsck failed", "checkpoint 1", "No checkpoint"], ["Writing delta"])
    if bytes(img) != before:
        n = sum(1 for o in range(0, len(img), 4096) if img[o:o + 4096] != before[o:o + 4096])
        t.failed += 1
        print(f"FAIL error mode: {n} blocks of the disk changed")
    rep, con = t.boot("maint", img, "verify", "stst.mode=maint")
    t.check("error mode in maintenance", rep, con, ["stack no", "done"], ["Folding pending"])

    # The check is not possible.
    rep, con = t.boot("unable", stub(args, 8), "verify")
    t.check("check not possible", rep, con,
            ["stack yes", "fsck unable", "service 0", "done"])
    print(f"{args.fs}: {t.failed} failed")
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
