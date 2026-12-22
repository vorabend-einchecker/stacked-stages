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

* checks the root file system (see `Checking the root file system`_) and
  folds pending checkpoints into it (see `Committing the root`_),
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
  ``rsync`` (3.2.4 or later recommended, see `Committing the root`_).
  Install ``rsync`` before the first checkpoint. Old distributions have an
  older one (Alpine 3.12: 3.1.3); stst works with it, but only warns about
  the danger described there.
* For the check of the root file system: its ``fsck.<type>``, e.g. from
  ``e2fsprogs`` or ``f2fs-tools``.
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

``stst.mode=stacked`` (default, ``stst.root=`` given)
   Pending checkpoints are folded, then the overlay is assembled as
   described above. A power loss discards all changes. An orderly shutdown
   commits them, if the service ``stst-checkpoint`` is set up and
   ``commit=manual`` is not given (see `Committing the root`_).

``stst.mode=maint``
   The recommended way to change the root file system: updates, package
   installation, configuration. ``stst-init`` first finishes everything
   pending (it folds the checkpoints), then starts the real init
   directly on the root file system, read-write or read-only as the
   kernel command line says (``rw`` is what you usually want here).

   To switch between the two, only change the value; ``stst.mode=`` can
   stay on the kernel command line. An unknown value gives a warning and
   counts as ``stacked``.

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
   committed. Without the service ``stst-checkpoint``, nothing is
   committed, whatever ``commit=`` says. Even ``rc-update`` only creates a symlink in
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

Two services, one after the other in the ``shutdown`` runlevel, after
``killprocs`` and before ``mount-ro``:

``stst-shutdown``
   Commits and unmounts all stacks **except** the root stack. It comes
   first: if a store lies on ``/``, its new generation is part of the
   changes of the root stack.
``stst-checkpoint``
   Saves the changes of the **root stack**, if a commit is wanted (see
   `Committing the root`_). It unmounts nothing: ``/`` stays in use until
   the end. Without it, the changes of the root stack are discarded with
   the tmpfs.

Enable them in ``stst.mode=maint`` (see above)::

   rc-update add stst-shutdown shutdown
   rc-update add stst-checkpoint shutdown

The whole order and the pitfalls, also with swap, are described in
``doc/usage.rst``, section "Shutdown".


Checking the root file system
=============================

With an active root stack, OpenRC cannot check the root file system: its
service ``fsck`` sees the overlay. So ``stst-init`` checks it, before the
fold and before the stack is built, and in the same way as OpenRC would.

``fsck=`` in ``stst.root=``:

``auto`` (default)
   ``fsck.<type> -p``: a quick check, complete only if the file system
   itself asks for it. It does not find damage that nobody has noticed yet.
``force``
   A complete check at every boot.
``off``
   No check, also if one is requested.

A single complete check is requested as usual with OpenRC:

* ``touch /forcefsck`` in the running system. At shutdown,
  ``stst-checkpoint`` writes the request to the root file system, with any
  value of ``commit=``; the service must be in the ``shutdown`` runlevel.
  The file is removed after a successful check, otherwise it stays. It is
  also handed on to the running system, so that OpenRC checks the other
  file systems, too.
* ``forcefsck`` on the kernel command line. This also works if nothing can
  be written to the root file system any more.

How it is done
   Usually ``fsck`` runs on the root file system mounted read-only. If it
   has repaired something and asks for a reboot (exit code 2 or 3), it
   runs a second time. If that finds no errors, the system reboots,
   because the kernel still has the old data; if it does, the repair has
   failed, and there is no reboot that could repeat for ever.

   ``f2fs`` cannot be checked like this. ``stst-init`` copies ``fsck.f2fs``
   to the RAM, unmounts the root file system, checks it and mounts it
   again. No reboot is necessary after a repair.

``/etc/fstab`` is not used
   On purpose, stst does not look at the ``/`` line of ``/etc/fstab``, also
   not at its check number (the last field). We advise against describing
   the root stack in ``fstab``. The line is for the boots without a root
   stack (``stst.mode=maint``, ``stst=off``, a failed assembly). Then OpenRC
   checks the root file system itself, with all its reactions, in
   ``stst.mode=maint`` in addition to ``stst-init``.

If the repair fails
-------------------

The system should still come up, so that it can be reached. The root stack
is built in an error mode:

* The root file system stays read-only. Pending checkpoints are not
  folded, but stacked, so the latest state is visible.
* **Nothing is committed at shutdown.** All changes are in the RAM only and
  are lost with the next reboot, also with ``commit=shutdown``. The same
  is true for other stacks whose store is on ``/``.
* The next boot tries again.

To repair it, boot with a shell instead of stst (``init=/bin/sh`` and
``ro``), or use another system, and run ``fsck.<type>`` by hand
(``fsck.f2fs`` needs ``-f`` on the mounted root file system).
Think about replacing the medium.

Telling OpenRC
   The service ``stst-fsck`` fails if the repair has failed::

      rc-update add stst-fsck boot

   The boot goes on, with ``ERROR: stst-fsck failed to start`` on the
   console. ``rc-status boot`` shows the service as stopped, and
   ``rc-service stst-fsck status`` ends with an exit code other than 0,
   e.g. for remote monitoring. Without a root stack, the service always
   starts: it has nothing to report, OpenRC checks the file system itself.
   ``stst info /`` and ``dmesg`` show the result, too.

Making other services depend on it
   Your decision. To keep a single service from running on a damaged
   system, e.g. a database, put this into ``/etc/conf.d/<service>``::

      rc_need="stst-fsck"

   The same line in ``/etc/conf.d/localmount`` (or ``/etc/conf.d/fsck``)
   comes close to what OpenRC does if it cannot repair the root file
   system itself: the boot stops. **Be careful with a remote system:**
   nearly everything needs ``localmount``, so after a failed repair there
   is no network and no SSH. Use it only if somebody can get to the
   console. stst does not set it by default, so that the system can be
   reached.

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

The exception are the signal files ``/.stst-commit-always`` and
``/.stst-nocommit-always``: they are committed like other files. The
``-once`` variants act only in the session they are created in (see
`Committing the root`_).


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
   either a complete checkpoint or none. Hooks can clean up before it
   (``preCheckpoint``, see ``usage.rst``).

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

``rsync --fsync`` puts every file on the medium before it takes the place of
the old one. This needs ``rsync`` 3.2.4 or later. An older one works, too,
with a warning: a power loss during the fold can then leave files without
content, and in the worst case a system that does not boot.

After the fold, ``stst-init`` starts itself again, because the fold may have
replaced the shell and the libraries it runs with.

If a fold fails (a damaged checkpoint, a full file system), the
checkpoints stay, and the overlay is assembled with them as additional
lower layers. They hide whatever the fold had done halfway, so the
running system sees the intended state. The next boot tries again.
Messages are on the console and in ``dmesg``. How to get out of this is
described in `When the fold keeps failing: maintenance twice`_.

``rsync`` is taken from the view, i.e. from the state the system is going
to have, together with its libraries. So the latest update is used, and an
``rsync`` installed in the running system is enough, as soon as it is part
of a checkpoint. Only if the view has no working ``rsync``, the one of the
root file system is used. If there is none at all, the fold does not
start, and nothing is changed.

When to commit
--------------

``commit=`` in ``stst.root=`` decides; the default is ``shutdown``. While
the system runs, all writes go to the RAM, whatever is chosen here.
A power loss always discards them, and the system starts again from the
last committed state. The choice is only about an orderly shutdown or
reboot:

+------------------------+------------------------------+------------------------------+
|                        | ``commit=shutdown``          | ``commit=manual``            |
+========================+==============================+==============================+
| A reboot               | keeps the changes            | discards the changes         |
+------------------------+------------------------------+------------------------------+
| To get the other       | ``/.stst-nocommit-once``     | ``stst commit /`` or         |
| behaviour once         | or ``stst discard /``        | ``/.stst-commit-once``       |
+------------------------+------------------------------+------------------------------+
| What is kept           | everything since the last    | only what was asked for;     |
|                        | boot, also log files and     | at that time also everything |
|                        | the like                     | since the last boot          |
+------------------------+------------------------------+------------------------------+
| Writes to the medium   | once per reboot, collected   | only for requested commits   |
+------------------------+------------------------------+------------------------------+
| Boot time              | with a fold after each       | with a fold only after a     |
|                        | orderly reboot; not after a  | requested commit             |
|                        | power loss                   |                              |
+------------------------+------------------------------+------------------------------+
| A forgotten commit     | impossible                   | loses the changes            |
+------------------------+------------------------------+------------------------------+
| An unwanted change     | is kept, unless suppressed   | is gone after the reboot     |
+------------------------+------------------------------+------------------------------+

Two typical uses:

* A system that runs for months and sees a power loss more often than a
  reboot. Here a reboot is maintenance, done by an admin on purpose, and
  ``commit=shutdown`` makes it the moment at which the work is saved. The
  medium is spared all the same: months of writes in the RAM become a
  single one.
* A system that is to start from the same state every time.
  ``commit=manual`` makes every change of that state an explicit decision.

Setting it up
-------------

In ``stst.mode=maint``:

#. Without further options (``commit=shutdown``, the default), a checkpoint
   is taken at every shutdown. With ``commit=manual`` in ``stst.root=``, it
   is taken only on request: ``stst commit /`` in the running system requests one
   for the next shutdown (only with changes), ``stst commit / --force``
   requests one in any case and makes the fold compare file contents.
   The request lives in ``/run`` and is lost with a power loss, together
   with the changes; ``stst info /`` shows it. Signal files work as for
   other stacks: ``touch /.stst-commit-once`` commits at the next
   shutdown, ``/.stst-nocommit-once`` suppresses one checkpoint, the
   ``-always`` variants act at every shutdown. Among the signal files, a
   commit request wins.

   ``stst discard /`` requests the opposite: the next shutdown saves nothing.
   All changes since the last boot are gone after the reboot, not only the
   latest ones; until then they stay in effect, and in the RAM. This includes
   new generations of other stacks, if their store is in the root stack and
   not on a file system of its own. To get rid of a package you have just
   installed::

      stst discard /
      reboot

   The last of ``stst commit /`` and ``stst discard /`` counts. Both win over
   ``commit=`` and all signal files.
#. Enable the service, in the shutdown runlevel::

      rc-update add stst-checkpoint shutdown

It runs after ``killprocs`` and ``savecache``, when nobody writes any
more, and before ``mount-ro``. ``stst info /`` lists the checkpoints that
wait for the fold (``deltas``) and a pending request (``requested``).
``localmount`` leaves ``/.stst-mnt`` mounted, because the service needs it;
a ``no_umounts`` line for it in ``/etc/conf.d/localmount`` (earlier
versions) is not necessary any more and does no harm.

Updating stst itself
--------------------

Install a new version of stst in ``stst.mode=maint``, not in the running
system. As part of a checkpoint it would work, too, but if the power fails
during that fold, the next boot could start with a mixture of old and new
files of stst. Checkpoints that still wait are folded by the old version at
this boot.

When the fold keeps failing: maintenance twice
----------------------------------------------

In ``stst.mode=maint``, stst stacks nothing: it tries the fold and then
starts the system directly on the root file system. If the fold fails, you
see the **old** state, without the changes in the checkpoints. They are not
lost; they wait in ``/.stst-delta.*``.

If the cause of the failure lies in the root file system itself (a missing
tool, an old version of stst), one maintenance is not enough:

* The repair has to be made in the root file system, so in maintenance.
* The fold has already run (and failed) at that point; it only runs again
  at the next boot.
* That fold makes the root file system equal to the checkpoints. A file
  that is also in a checkpoint gets the content of the checkpoint, and the
  repair of that file is lost again.

So:

#. Boot with ``stst.mode=maint``. Repair the cause. Do not delete the
   checkpoints.
#. Boot with ``stst.mode=maint`` **again**. The fold now succeeds; the
   console shows it, and ``ls /.stst-delta.*`` finds nothing.
#. Check the repair. If a checkpoint has overwritten it, repeat it. Now
   nothing is pending any more that could overwrite it.
#. Boot normally.

The second maintenance can be skipped if no checkpoint contains the
repaired files. ``unsquashfs -l /.stst-delta.<seq>`` lists its content.

An example from practice: ``rsync`` was not installed on a Raspberry Pi,
and every fold failed (``rsync: not found``). The system went on running
with the stacked checkpoints. ``apk add rsync`` in the running system did
not help: it went to the upper layer and from there into the next
checkpoint, but the stst of that time looked for ``rsync`` in the root file
system only. The new version of stst takes it from the checkpoints, but
stst itself is started from the root file system and had to be installed
there. An older ``/etc/init.d/stst-shutdown``, copied in the running
system, was part of a checkpoint as well. Hence:

#. First maintenance: install the new stst. The old state is visible, even
   ``rsync`` seems to be missing.
#. Second maintenance: the new stst folds all checkpoints with the
   ``rsync`` found in them. ``rsync`` is in the root file system now, but
   so is the old ``/etc/init.d/stst-shutdown``.
#. Install the new stst once more, check the runlevels
   (``rc-update show``), boot normally.

Things to know:

* In ``stst.mode=maint`` there is no overlay to take the checkpoints.
  If the fold fails there, the system runs on a partly folded root file
  system; repairing it is part of the maintenance. A later fold of the
  remaining checkpoints overwrites changes made in that maintenance (see
  above).
* After a boot with ``stst=off``, pending checkpoints are folded at the
  next active boot, also over changes made in the meantime.
* Space: a fold needs room for the compressed checkpoint plus the
  changed files plus the largest single file. A checkpoint is refused if
  it does not fit; the changes of that session are then lost.
* stst keeps no checksums of its own. Silent data corruption on the
  volume is a matter of the volume (RAID or similar).
* ``-once`` signal files belong to the running session. Created in
  maintenance, they have no effect: the next start removes them
  (``-always`` files stay).
* ``fold.checksum`` in ``stst.root=`` decides which file contents the fold
  compares. ``auto`` (default): all files in the checkpoints; after ``stst
  commit / --force`` like ``on``. ``on``: the whole root file system; this
  finds nothing more, but reads all data once. ``off``: none, only size and
  time.

  ``off`` has a gap: a file whose content changed while size and time stayed
  the same is not folded, and its new content is lost. This happens after
  ``cp -p`` or ``touch -r``, but also without any intent if the clock went
  back after a power loss.

Security considerations
-----------------------

stst hardens against power loss, not against an attacker with root
rights: root can always remount the lower layer read-write. Checking the
integrity of the root file system is a job for other tools (signatures,
dm-verity, IMA, AIDE and the like). Comparing files by size and time only
has three sides for an attacker; which of them apply depends on
``fold.checksum``. They are described openly, as effects and
counter-measures; security by obscurity is no security.

Partly locked out (``off`` only)
   A change in the running system with the same size and time lives in
   the upper layer. Without a checkpoint it is gone after the reboot, with
   every setting; with one, a fold with ``off`` does not take it over. This
   is incidental, not a promise: a change that also changes the time is
   committed like any other, and until the fold it is part of the
   checkpoint (visible again when a failed fold stacks it). ``auto`` and
   ``on`` take it over.
Hidden (all settings)
   The fold does not find a manipulation already in the root file system
   (written in maintenance, with ``stst=off``, through
   ``/.stst-mnt/lower`` or offline): files that no checkpoint contains are
   not compared with anything else. If a later legitimate checkpoint
   contains the same file, ``auto`` and ``on`` overwrite the manipulation;
   with ``off`` it stays if size and time are the same.
Traces wiped (``off`` only)
   Many attacks take detours. A manipulation with the same size and time,
   for example of a program that grants privileges, can give an attacker
   the rights to reach his actual goals in the running system. Those
   further changes need no hiding; with ``commit=shutdown`` they are
   committed as usual. With ``off``, the next regular boot takes the
   manipulation itself back, because the fold does not take it over.
   Afterwards the root file system shows the result, but no longer the way
   to it. Counter-measures: ``auto`` and ``on`` take the manipulation into
   the root file system, so it stays detectable instead of being wiped.
   Without a checkpoint it is gone all the same, so integrity checks must
   cover the running system, not only the root file system after a reboot.
