===============
Power-loss test
===============

Checks the commit of the root stack (checkpoint and fold) against power
failures at many points in time, in a virtual machine.

How it works
============

#. ``build.sh`` makes a small Alpine root file system with stst, a kernel
   and an initrd.
#. ``powerloss.py`` boots it in QEMU. The disk is served by the program
   itself (NBD), which records all writes and flushes: one boot that
   changes the system and takes a checkpoint, and one that folds it.
#. From the recording it makes disk images as the power failure would have
   left them. Everything before the last flush is on the disk. Of the
   writes after it, ``all``, ``none`` or a ``random`` half arrived. Killing
   the virtual machine would only give the harmless case ``all``.
#. Each image is booted twice and checked:

   * The system comes up, with the root stack.
   * Power failure during the checkpoint: the old or the new state is
     visible, completely. During the fold: always the new one.
   * The root file system equals the visible state, nothing is left over.
   * ``fsck`` finds no errors.

The change is like an update: it replaces the programs and libraries that
``stst-init`` itself needs (busybox, musl, rsync, stst), and changes and
deletes files. The kernel is told to write back early, as it would happen in
a long fold on a slow medium (``--no-flush`` turns this off).

Usage
=====

As root, with QEMU, ``f2fs-tools`` or ``e2fsprogs``, Python 3 and Docker::

   mkdir /tmp/pw
   docker run --rm -v "$PWD:/src:ro" -v /tmp/pw:/out alpine \
       /src/test/power/build.sh /src /out
   test/power/powerloss.py /tmp/pw --fs f2fs --cuts 20

``--cuts`` is the number of points in time per phase. The points depend on
``--seed``. With access to ``/dev/kvm``, a boot takes a few seconds, without
it up to a minute. The consoles of failed cases are in the build directory.

File system check
=================

``fsck.py`` uses the same virtual machine for the check of the root file
system by ``stst-init``::

   test/power/fsck.py /tmp/pw --fs f2fs

It boots disks with a damaged file system: repaired (f2fs without, ext4 with
a reboot), requested with ``/forcefsck`` or on the kernel command line, not
repairable (error mode: nothing may write to the disk), and not possible.

Limits
======

The simulation assumes that the disk keeps what it has confirmed with a
flush, and that a block is written completely or not at all. It says
nothing about SD cards that do not (wear, sudden death, damage to
neighbouring blocks). That needs tests on real hardware.
