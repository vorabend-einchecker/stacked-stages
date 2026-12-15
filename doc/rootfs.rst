===========================
stst – The root file system
===========================

``stst-init`` turns ``/`` into an overlay over the root file system. The
root file system itself stays read-only; all changes go to a tmpfs. This
protects the root file system against power loss and makes every boot
start from a known state.

This document covers the root stack only. Stacks below the root (like
``/usr/src``) are described in the user guide (``usage.rst``).

.. contents::
   :local:


How it works
============

The kernel, or the initramfs, mounts the root file system as usual and
starts the program given by ``init=``. With ``init=/sbin/stst-init`` this
is stst. As the first process (PID 1) it

* remounts the root file system read-only,
* builds the overlay below ``/.stst-mnt``, with the root file system as
  the lower layer and a tmpfs as the upper layer,
* takes all existing mounts (``/dev``, ``/proc``, ``/sys``, a separate
  ``/usr`` …) into the overlay, creates ``/run`` as tmpfs and writes its
  runtime record there,
* switches to the overlay with ``pivot_root`` and starts the real init
  with the same process id.

Every step is shown on the console and written to the kernel log
(``dmesg | grep stst-init``).

After the boot:

``/``
   the overlay, writable; source ``stst:root@plain`` in
   ``/proc/self/mountinfo``
``/.stst-mnt/lower``
   the root file system, read-only
``/.stst-mnt/rw/upper``
   all changes since the boot

The root file system is read-only also if the kernel command line says
``rw``: OverlayFS does not allow changes to its lower layer while it is
mounted, and only a read-only file system survives power loss safely.


Requirements
============

* ``/sbin/stst``, ``/usr/lib/stst`` and a shell on the root file system.
  ``make install`` installs them, the symlink ``/sbin/stst-init`` and the
  empty directory ``/.stst-mnt``.
* A separate ``/usr`` must be mounted before ``stst-init`` runs, e.g. by
  the initramfs.
* The kernel module ``overlay``, built in or loadable from the root file
  system; for committing the root also ``loop`` and ``squashfs``.
* For committing the root: ``mksquashfs`` (``squashfs-tools``) and
  ``rsync`` on the root file system.
* An initramfs, if there is one, must pass ``init=`` on. Alpine
  ``mkinitfs`` does (checked on a Raspberry Pi with the root on LVM).


Kernel command line
===================

Example for ``cmdline.txt`` on a Raspberry Pi (one line)::

   root=/dev/vg0/root rootfstype=f2fs ro console=ttyAMA0,115200 init=/sbin/stst-init stst.root=store=plain,upper.opts=size=25%

``stst export-as kernel-cmdline -o store=plain / /`` prints the two stst
parameters with all defaults.

``init=/sbin/stst-init``
   Starts stst. Without it, nothing of stst runs at boot.
``stst.root=<options>``
   The options of the root stack, written like mount options. Currently
   ``store=plain`` (the root file system as it is) with ``upper=tmpfs``.
   ``upper.opts`` sets the tmpfs options, e.g. ``size=25%``; without a
   size, tmpfs takes half of the RAM.
``stst.init=<path>``
   The real init, default ``/sbin/init``. ``originit=`` is an alias.
   Arguments of ``stst-init`` are passed on.
``stst.onerror=init|shell|panic``
   What happens if the stack cannot be assembled, see `Failures`_.
``stst.mode=maint``
   Maintenance, see `Modes`_.
``stst=off``
   Emergency, see `Modes`_. ``overlay=disable`` is an alias.

Parameters with a dot are not passed to init as environment by the
kernel; ``stst-init`` reads ``/proc/cmdline`` itself.


Modes
=====

Active (``stst.root=`` given)
   Pending checkpoints are folded, then the overlay is assembled as
   described above. Changes are lost at the next boot, unless they are
   committed (see `Committing the root`_).

``stst.mode=maint``
   The recommended way to change the root file system: updates, package
   installation, configuration. ``stst-init`` first finishes everything
   pending (it folds the checkpoints), then starts the real init
   directly on the root file system, read-write or read-only as the
   kernel command line says (``rw`` is what you usually want here).

``stst=off``
   Emergency only, not for regular use. stst does nothing at all and
   leaves everything pending untouched, so that you can repair the
   system, grow a file system and the like. The real init starts on the
   root file system exactly as the kernel mounted it.

Without ``stst.root=``
   Same as ``stst=off``. ``init=/sbin/stst-init`` alone does no harm.

.. important::

   With an active root stack, every change to the root file system is
   lost at the next boot, configuration included, unless it is
   committed. Even ``rc-update`` only creates a symlink in
   ``/etc/runlevels``, which lives in the tmpfs. Set the system up in
   ``stst.mode=maint``.

fstab
=====

Keep the ``/`` line of ``/etc/fstab`` as it is: it describes the root
device the way it is mounted without stst, in maintenance, with
``stst=off`` and after a fallback. This is the reference state the
system falls back to; the active stack is a layer on top of it, defined
by the kernel command line alone.

Do not add an ``stst`` line for ``/``. stst does not check this; such a
line is simply wrong in one of the two situations.

With an active stack, OpenRC remounts ``/`` read-write according to the
``fstab``. This affects the overlay only; the root device below
``/.stst-mnt/lower`` stays read-only.


Failures
========

If a step fails before the switch, ``stst-init`` undoes everything it
did, gives the root file system back its original read-only or
read-write state, and then follows ``stst.onerror``:

``init`` (default)
   Boots the root file system without overlay, as the kernel mounted it.
   The device stays reachable; the reason is on the console and in
   ``dmesg``.
``shell``
   Starts ``/bin/sh`` as PID 1 on the console. Leaving the shell ends
   PID 1, and the kernel panics (and reboots according to ``panic=``).
``panic``
   Ends ``stst-init``; the kernel panics.

To check the fallback, boot once with an invalid option, e.g.
``stst.root=store=plain,upper.opts=nonsense``. The system must come up
normally, with the failure in ``dmesg``.


Shutdown
========

The root stack needs nothing at shutdown: ``mount-ro`` makes ``/``
read-only, and the tmpfs is discarded.

``stst-shutdown`` unmounts the other stacks managed by mount before
``localmount`` does, so that their commit happens. It leaves the root
stack alone. Enable it in ``stst.mode=maint`` (see above) and start it::

   rc-update add stst-shutdown boot
   rc-service stst-shutdown start

OpenRC stops only started services at shutdown; a service that was only
added to a runlevel is skipped until the next boot.


Reserved names
==============

All names ``/.stst-*`` in the root directory belong to stst. They are
never part of a checkpoint and never folded:

``/.stst-mnt``
   assembly area and diagnostic view (``lower``, ``rw``, and the
   pending checkpoints after a failed fold)
``/.stst-delta.<seq>``
   checkpoint waiting for the fold
``/.stst-delta.<seq>.part``
   checkpoint being written; removed at the next boot
``/.stst-delta.<seq>.checksum``
   marker: the checkpoint comes from ``stst commit / --force``, the fold
   compares contents
``/.stst-tmp``
   working directory of the fold

The exception are the signal files ``/.stst-commit-once``,
``/.stst-commit-always``, ``/.stst-nocommit-once`` and
``/.stst-nocommit-always`` (see `Committing the root`_).


Committing the root
===================

The root overlay cannot be unmounted while the system runs, and its
lower layer must not change while it is mounted. A commit is therefore
split in two:

Checkpoint at shutdown
   After ``killprocs``, the service ``stst-checkpoint`` saves the upper
   layer as one new file on the root file system,
   ``/.stst-delta.<seq>`` (a SquashFS image). The file is written under a
   temporary name and renamed when complete, so a power loss leaves
   either a complete checkpoint or none.

Fold at the next boot
   ``stst-init`` applies the pending checkpoints to the root file system,
   oldest first, before the overlay is mounted and before any service
   runs. Each checkpoint is deleted only after it is applied completely.

The fold mounts all pending checkpoints over the root file system as a
read-only OverlayFS view and makes the root file system equal to that
view with ``rsync``, over the whole tree, in one pass. This takes some
time at boot. The fold changes the root file system in place: it is not
atomic, but it can be repeated. If the power fails during a fold, the
next boot simply runs it again.

If a fold fails (a damaged checkpoint, a full file system), the
checkpoints stay, and the overlay is assembled with them as additional
lower layers. They hide whatever the fold had done halfway, so the
running system sees the intended state. The next boot tries again.
Messages are on the console and in ``dmesg``.

Setting it up
-------------

In ``stst.mode=maint``:

#. Add ``commit=shutdown`` to ``stst.root=`` to take a checkpoint at
   every shutdown. Without it (``commit=manual``), a checkpoint is taken
   only on request: ``stst commit /`` in the running system requests one
   for the next shutdown (only with changes), ``stst commit / --force``
   requests one in any case and makes the fold compare file contents.
   The request lives in ``/run`` and is lost with a power loss, together
   with the changes; ``stst info /`` shows it. Signal files work as for
   other stacks: ``touch /.stst-commit-once`` commits at the next
   shutdown, ``/.stst-nocommit-once`` suppresses one checkpoint, the
   ``-always`` variants act at every shutdown. A commit request wins.
#. Keep ``/.stst-mnt`` mounted at shutdown. ``localmount`` unmounts all
   file systems when going down; without the upper layer there is
   nothing to save. In ``/etc/conf.d/localmount``::

      no_umounts="/.stst-mnt|/.stst-mnt/.*"

#. Enable the service, in the shutdown runlevel::

      rc-update add stst-checkpoint shutdown

It runs after ``killprocs`` and ``savecache``, when nobody writes any
more, and before ``mount-ro``. ``stst info /`` lists the checkpoints that
wait for the fold (``deltas``) and a pending request (``requested``).

Things to know:

* In ``stst.mode=maint`` there is no overlay to take the checkpoints.
  If the fold fails there, the system runs on a partly folded root file
  system; repairing it is part of the maintenance. A later fold of the
  remaining checkpoints overwrites changes made in that maintenance.
* After a boot with ``stst=off``, pending checkpoints are folded at the
  next active boot, also over changes made in the meantime.
* Space: a fold needs room for the compressed checkpoint plus the
  changed files plus the largest single file. A checkpoint is refused if
  it does not fit; the changes of that session are then lost.
* stst keeps no checksums of its own. Silent data corruption on the
  volume is a matter of the volume (RAID or similar).
* ``-once`` signal files belong to the running session: create them
  while the stack is active. Created in maintenance, they are part of the
  root file system and are removed only by a checkpoint; a
  ``/.stst-nocommit-once`` created there suppresses every checkpoint
  until it is removed by hand.
* ``rsync`` compares files by size and time. A file whose content
  changed while size and time stayed the same (e.g. after ``cp -p`` or
  ``touch -r``) is not transferred by the fold, unless the fold compares
  contents. ``fold.checksum`` in ``stst.root=`` decides: ``auto``
  (default) compares contents after ``stst commit / --force``, ``on`` at
  every fold (reads the whole root file system), ``off`` never. So if
  you change contents on purpose without changing size and time, commit
  with ``stst commit / --force``; this is the only way to get such a
  change into the root file system, by design.

Security considerations
-----------------------

stst hardens against power loss, not against an attacker with root
rights: root can always remount the lower layer read-write. Checking the
integrity of the root file system is a job for other tools (signatures,
dm-verity, IMA, AIDE and the like). The quick check of ``rsync`` has
three sides for an attacker. They are described openly, as effects and
counter-measures; security by obscurity is no security.

Partly locked out
   A change in the running system with the same size and time lives in
   the upper layer. Without a checkpoint it is gone after the reboot;
   with one, the fold does not take it over. This is incidental, not a
   promise: a change that also changes the time is committed like any
   other, and until the fold it is part of the checkpoint (visible again
   when a failed fold stacks it).
Hidden
   A manipulation already in the root file system (written in
   maintenance, with ``stst=off``, through ``/.stst-mnt/lower`` or
   offline) with the same size and time stays invisible to the fold: a
   later legitimate checkpoint with the same file and the same size and
   time does not overwrite it. ``fold.checksum=on`` or ``stst commit /
   --force`` help, but only for files a checkpoint contains.
Traces wiped
   Many attacks take detours. A manipulation with the same size and time,
   for example of a program that grants privileges, can give an attacker
   the rights to reach his actual goals in the running system. Those
   further changes need no hiding; with ``commit=shutdown`` they are
   committed as usual. The manipulation itself is taken back by the next
   regular boot, because the fold does not take it over. Afterwards the
   root file system shows the result, but no longer the way to it.
   Counter-measures: integrity checks must cover the running system, not
   only the root file system after a reboot. ``fold.checksum=on`` takes
   the manipulation into the root file system, so it stays detectable
   instead of being wiped. Until the fold, it is also part of the
   checkpoint.
