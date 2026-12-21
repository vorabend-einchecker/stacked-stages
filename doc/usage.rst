=================
stst – User guide
=================

.. contents:: Contents
   :depth: 2

This guide shows how to set up and operate stacks with stst. The design
behind it is described (in German) in ``doc/design.rst``.


Concepts in brief
=================

Stack
   A directory tree, e.g. ``/usr/src``, that stst assembles from stages:
   a read-only **generation** at the bottom and a writable **upper**
   stage on top, joined by OverlayFS.

Generation
   An immutable image of the tree (a SquashFS file). A **commit** builds
   a new generation from the current view of the stack and switches to
   it atomically. Power loss during a commit leaves the previous
   generation in place.

Store
   The directory holding the generations and the pointers ``current``,
   ``valid`` and ``previous``. Default location:
   ``/var/lib/stst/<name>``.

Upper
   Where changes go while the stack is mounted. With ``upper=tmpfs``
   (the default) they live in RAM and are lost unless committed.

Manager
   Who mounts and unmounts a stack. A stack is **managed by mount** (an
   ``stst`` line in ``/etc/fstab`` or ``mount -t stst``) or **managed by
   OpenRC** (a service ``stst.<name>`` configured in ``/etc/conf.d``).
   ``stst info`` shows it as ``managed-by``, and where the definition
   comes from as ``defined-by``.


Installation
============

::

   make install

This installs ``/sbin/stst`` with the helpers ``mount.stst``,
``umount.stst`` and ``stst-init``, the library in ``/usr/lib/stst``, the
init scripts ``/etc/init.d/stst``, ``/etc/init.d/stst-shutdown`` and
``/etc/init.d/stst-checkpoint``, the directories for hooks in
``/etc/stst/hooks`` (see `Hooks`_), and the empty directory ``/.stst-mnt``
for the root stack. stst needs the kernel modules ``loop``, ``squashfs`` and
``overlay`` and the tools ``mksquashfs``/``unsquashfs`` (package
``squashfs-tools``); committing the root stack also needs ``rsync``.


Sources and the store location
==============================

The source of a stack is the store directory:

* ``%stst/<dir>`` stands for ``<dir>`` below the store directory,
  ``/var/lib/stst`` by default. ``%stst/kernel-src`` is
  ``/var/lib/stst/kernel-src``.
* An absolute path uses that directory directly.
* For stacks managed by OpenRC, a missing ``STST_SOURCE`` means
  ``%stst/<name>``.

The store directory is set globally with ``STST_STOREDIR`` (environment,
``/etc/rc.conf`` or ``/etc/conf.d/stst``). The store must not lie inside
the stack itself.

.. note::

   util-linux ``mount`` turns a relative source into an absolute path if
   a path of that name exists in the current directory. The ``%`` prefix
   avoids this in practice. With util-linux, ``mount -c``
   (``--no-canonicalize``) switches the behaviour off completely.


Stacks managed by mount
=======================

Ad hoc, without fstab
---------------------

Create the first generation from the existing tree, then mount the
stack. ``--clear`` empties the tree below the mount point after the
generation has been built; without it, the old tree stays below the
mounted stack::

   # stst init -o name=kernel-src,store=squashfs %stst/kernel-src /usr/src --clear
    * Creating first generation of kernel-src from /usr/src
    *   Building generation 00001 ...                                    [ ok ]
    *   Sealing generation 00001 ...                                     [ ok ]
    *   Setting pointers (current: none -> 00001) ...                    [ ok ]
    *   Validating generation 00001 ...                                  [ ok ]
    *   Cleaning up store ...                                            [ ok ]
    *   Clearing /usr/src ...                                            [ ok ]

   # mount -t stst -o name=kernel-src,store=squashfs %stst/kernel-src /usr/src
    * Mounting kernel-src staged stack at /usr/src
    *   Store /var/lib/stst/kernel-src ...                               [ ok ]
    *   Generation 00001 (read-only) at /usr/src ...                     [ ok ]
    *   Upper tmpfs at /run/stst/kernel-src/rw ...                       [ ok ]
    *   Overlay stst:kernel-src@00001 at /usr/src ...                    [ ok ]
    *   Runtime record /run/stst/kernel-src/stack ...                    [ ok ]

Mounting is repeatable: steps that are already done are reported as
``ok``.

With fstab
----------

::

   %stst/kernel-src  /usr/src  stst  name=kernel-src,store=squashfs,commit=shutdown  0 0

Then ``stst init kernel-src`` and ``mount /usr/src``. Add ``noauto`` if
the stack should not be mounted at boot.

Unmounting
----------

Always unmount with ``umount.stst``::

   # umount.stst /usr/src
    * Unmounting kernel-src staged stack at /usr/src
    *   Checking /usr/src for users ...                                  [ ok ]
    *   Building generation 00003 ...                                    [ ok ]
    *   Sealing generation 00003 ...                                     [ ok ]
    *   Setting pointers (current: 00002 -> 00003) ...                   [ ok ]
    *   Validating generation 00003 ...                                  [ ok ]
    *   Cleaning up store ...                                            [ ok ]
    *   Unmounting overlay at /usr/src ...                               [ ok ]
    *   Discarding upper tmpfs at /run/stst/kernel-src/rw ...            [ ok ]
    *   Unmounting generation 00003 at /usr/src ...                      [ ok ]

Whether a commit happens depends on ``commit=`` (``shutdown`` commits,
``manual`` does not) and on the signal files (see below).

.. warning::

   A plain ``umount /usr/src`` removes only the overlay. The generation,
   the upper tmpfs and the runtime record stay, and no commit happens.
   busybox ``umount`` never calls ``umount.stst``. If it happened anyway,
   ``umount.stst /usr/src`` finishes the job. If the upper still holds
   changes, it refuses, because they cannot be committed without the
   overlay: mount the stack again (the overlay comes back on top of the
   existing upper) and unmount it with ``umount.stst``, or discard the
   changes explicitly with ``stst discard kernel-src``.

At shutdown, ``localmount`` would unmount the stacks like plain file
systems, without commit. The service ``stst-shutdown`` keeps ``localmount``
from doing that and unmounts them the stst way, innermost first::

   rc-update add stst-shutdown shutdown

It runs after ``killprocs``: a forgotten login in a stack does not prevent
the commit, because it has been ended by then. See `Shutdown`_.


Shutdown
========

OpenRC stops all services first and then *starts* the services of the
``shutdown`` runlevel. Both stst services belong there::

   rc-update add stst-shutdown shutdown
   rc-update add stst-checkpoint shutdown    # only with a root stack

The order at shutdown:

+---------------------+--------------------------------------------------+
| Step                | What happens to the stacks                       |
+=====================+==================================================+
| services stop       | ``stst.<name>`` commits and unmounts its stack;  |
|                     | refused if the stack is in use. ``localmount``   |
|                     | is not stopped, because the two stst services    |
|                     | need it.                                         |
+---------------------+--------------------------------------------------+
| ``killprocs``       | ends all remaining processes                     |
+---------------------+--------------------------------------------------+
| ``savecache``       |                                                  |
+---------------------+--------------------------------------------------+
| ``stst-shutdown``   | commits and unmounts all stacks still mounted,   |
|                     | except ``/``: those managed by mount, and as a   |
|                     | fallback those whose service failed to stop      |
+---------------------+--------------------------------------------------+
| ``stst-checkpoint`` | saves the changes of the root stack; unmounts    |
|                     | nothing (see ``doc/rootfs.rst``)                 |
+---------------------+--------------------------------------------------+
| ``mount-ro``        | unmounts the rest or makes it read-only          |
+---------------------+--------------------------------------------------+

Things to know:

* Do not add the two services to another runlevel: OpenRC skips a service
  at shutdown that counts as started. Started by hand, they refuse to run
  for the same reason. If ``stst-shutdown`` was in the ``boot`` runlevel
  (earlier versions)::

     rc-update del stst-shutdown boot
     rc-service stst-shutdown zap

* ``localmount`` unmounts nothing at shutdown any more; ``mount-ro`` does
  it. Some services that ``localmount`` uses (``modules``, ``lvm``,
  ``swclock``) are started again for a moment.
* ``/var/log/rc.log`` ends before the ``shutdown`` runlevel. Messages of
  the two services are on the console only. If they are missing there,
  although the services run: with ``console=<tty>`` and a login on the same
  tty, the Alpine initramfs connects init to the tty itself, and the end
  of ``getty`` cuts it off. With an active root stack, ``stst-init``
  connects init to ``/dev/console``, which is not affected.

Swap
----

The upper stages are tmpfs and can be swapped out. Both services therefore
keep swap on until everything is saved. Otherwise OpenRC would switch it off
early, the upper stages would go back into RAM, and there may be too little
left for ``mksquashfs``: the changes would be lost. Nothing has to be
configured. In particular, remove a ``stop_pre`` in ``/etc/conf.d/swap`` that
keeps swap on.

* Swap partition: stays on until the reboot, which does no harm.
* Swap file: the last of the two services stops the service ``swap``, so that
  ``mount-ro`` can unmount the file system with the file. This switches off all
  swap, also if activated by hand. If the upper stage of ``/`` does not fit into
  RAM, the kernel ends ``swapoff`` (``Out of memory: Killed process``): the
  changes are saved, but that file system is not unmounted cleanly. Use a swap
  partition for such large upper stages.
* Do not put a swap file on the root file system below a root stack
  (``/.stst-mnt/lower``): it could not be made read-only again.
* If swap is listed in ``fstab`` but the service ``swap`` is in no runlevel,
  the shutdown activates it. Add ``noauto`` to the line to prevent that. With
  ``noauto``, swap is not activated at boot either.


Stacks managed by OpenRC
========================

A service per stack, configured in ``/etc/conf.d/stst.<name>``::

   # /etc/conf.d/stst.kernel-src
   STST_TARGET=/usr/src
   STST_STORE=squashfs
   STST_COMMIT=shutdown
   STST_SQUASHFS_OPTS='-force-uid|root|-force-gid|root'

``STST_SOURCE`` defaults to ``%stst/kernel-src``. General defaults for
all services go to ``/etc/conf.d/stst`` or ``/etc/rc.conf``; a variable
``STST_<KEY>_<name>`` there applies to one stack only, e.g.
``STST_UPPER_OPTS_kernel_src``.

::

   ln -s stst /etc/init.d/stst.kernel-src
   rc-service stst.kernel-src describe     # commands with help texts
   rc-service stst.kernel-src init         # first generation, tree kept
   rc-service stst.kernel-src start
   rc-update add stst.kernel-src boot

Service commands: ``start``, ``stop``, ``init``, ``init_clear``,
``commit``, ``commit_force``, ``discard``, ``info``, ``validate``,
``gc``. ``status`` is the built-in command of OpenRC.

A ``noauto`` line in fstab with the same ``name=`` can define the stack
as well; conf.d fills the options missing there (this combination is
still being explored). Without ``noauto``, the stack is managed by mount
and the service refuses to start.


Operating a mounted stack
=========================

The command ``stst`` works for both managers. A stack is given by name
or mount point; a mounted stack is operated with the definition it was
mounted with.

::

   stst list                    # known and mounted stacks
   stst info kernel-src         # manager, definition, state, generations
   stst commit kernel-src       # commit now, then mount again
                                # (root stack: at the next shutdown)
   stst commit kernel-src --force   # also without changes
   stst discard kernel-src      # drop all changes, mount again
                                # (root stack: at the next shutdown)
   stst validate kernel-src     # set valid to current
   stst gc kernel-src           # remove old generations and leftovers

Example session::

   # echo test >/usr/src/new
   # stst info kernel-src
   stack        kernel-src
   managed-by   mount
   defined-by   mount options
   source       %stst/kernel-src (/var/lib/stst/kernel-src)
   store        squashfs
   target       /usr/src
   options      name=kernel-src,store=squashfs
   mounted      generation 00001 with upper tmpfs
   changes      yes
   current      00001
   valid        00001
   previous     -
   generations  00001
   leftovers
   # stst commit kernel-src

If mksquashfs fails, e.g. for lack of memory, it is run once more with one
thread and little memory. That takes longer; the message ``second try with less
memory`` tells it. If it appears often, add swap or make the upper stage
smaller. With ``-b 1M`` and little RAM, use a smaller block size or add
``-single-reader`` (mksquashfs 4.7 and later) to ``squashfs.opts``.

While a generation is built, mksquashfs shows its progress bar if the
output goes to a terminal, e.g. the console at shutdown (option
``progress``: ``auto`` by default, ``on`` or ``off``)::

    *   Building generation 00004:
   [=========================================-      ] 41321/52130  79%
    *   Building generation 00004 ...                                    [ ok ]

A commit is refused while the stack is in use, e.g. by an open file; stst names
the processes. While the generation is built, the mount point shows the old one,
read-only. By default only one generation is kept (``keep=1``); the previous one
is removed once the new one is validated.


Turning an experiment into configuration
========================================

``stst export-as`` prints the definition of a stack, e.g. one mounted
by hand that works, as configuration. It only prints; redirect the
output where it belongs::

   # stst export-as fstab kernel-src
   /var/lib/stst/kernel-src /usr/src stst name=kernel-src,store=squashfs,upper=tmpfs,upper.opts=mode=0755,mode=stacked,commit=shutdown,commit.fs=one,keep=1,gc=auto,validate=build,onerror=ro,busy=proc,hookdir=/etc/stst/hooks,ptr=symlink,squashfs.comp=xz,squashfs.opts=,delta.format=squashfs,fold.checksum=auto,ovl.opts=redirect_dir=off|metacopy=off|index=off,signal.owner=root,noauto 0 0

   # stst export-as confd kernel-src >/etc/conf.d/stst.kernel-src
   # cat /etc/conf.d/stst.kernel-src
   # /etc/conf.d/stst.kernel-src
   # exported by "stst export-as confd kernel-src"
   STST_TARGET='/usr/src'
   STST_SOURCE='/var/lib/stst/kernel-src'
   STST_STORE='squashfs'
   STST_UPPER='tmpfs'
   STST_MODE='stacked'
   STST_COMMIT='shutdown'
   STST_KEEP='1'
   ...

The export is meant to keep working when a default of stst changes in a
later version:

* The store is written as absolute path, even if it was given as
  ``%stst/<dir>``.
* All options are written with their effective value, also if they were
  not set, except ``progress`` (display only), ``lower`` and
  ``upper.path`` (derived from target and name), which are written only
  if set.
* ``upper.opts`` and ``ovl.opts`` are merged key by key with their
  defaults, like mount does with its options; the export contains the
  effective sum.

Before updating stst, export your stacks and use the output as
configuration: the update then keeps the behaviour of your installation,
and you can try new defaults separately. Defaults of the tools and the
kernel (mksquashfs block size, tmpfs size) are not covered.

The fstab line always contains ``noauto``; remove it to mount the stack
at boot. ``export-as kernel-cmdline`` is for the root stack only (see
`The root stack`_).

The root stack
==============

``stst-init`` makes ``/`` an overlay over the read-only root file system,
started with ``init=/sbin/stst-init stst.root=store=plain`` on the kernel
command line. Modes, failure handling, requirements and examples are in
the separate document ``rootfs.rst``.

Signal files
============

Signal files in the root of the stack control the commit at the next
unmount (shutdown or ``umount.stst``):

``.stst-commit-once``
   Commit at the next unmount, also with ``commit=manual``. Removed
   before the build, never part of a generation.
``.stst-commit-always``
   Commit at every unmount. It is committed itself and stays in effect
   until it is deleted.
``.stst-nocommit-once``
   No commit at the next unmount, also with ``commit=shutdown``.
``.stst-nocommit-always``
   No commit at unmount until it is deleted. The file itself needs a
   commit, too, otherwise it is gone after the unmount: create it, then
   ``stst commit <name>``.

A commit request wins over a no-commit request. Without other changes,
no new generation is built. Only files owned by root count; set
``signal.owner=<user>`` or ``signal.owner=any`` to change that.

::

   touch /usr/src/.stst-commit-once
   umount.stst /usr/src


Hooks
=====

Hooks are your own programs at fixed points: executable files in
``/etc/stst/hooks/<hook>/`` (option ``hookdir``), run in the order of their
names. ``make install`` creates these directories. The ``README.rst`` in each
tells what the hook is for; ``/etc/stst/hooks/README.rst`` describes order and
environment.

Mounting
   ``preMount``, the stack is mounted, then one of ``postMount``,
   ``onDegraded`` (only the read-only generation) and ``onMountFail``.
Unmounting
   ``preUmount``; stst refuses if the stack is in use; ``preDiscard``, if changes are thrown away; with a requested
   commit ``preCommit``, the commit and ``postCommit``; the stack is
   unmounted, ``postUmount``.
``stst commit`` and ``stst discard``
   Unmounting, then mounting, with all these hooks.
The root stack
   Only ``preCheckpoint``, at shutdown.

Use the variables from the environment for the content of a stack:
``$STST_TARGET``, but ``$STST_VIEW`` in ``postCommit``, where the stack has
already left its mount point.

A hook cannot stop anything; if it fails, there is a warning. stst itself may
still refuse to go on, e.g. because the stack is in use. The stack then stays
mounted, and nothing undoes what ``preUmount`` did.

``make install`` also installs two hooks. To switch one off: ``chmod -x`` (the
next ``make install`` switches it on again).

``postMount/50-fstab``
   After ``stst commit`` and ``stst discard``, mounts the file systems again
   that ``/etc/fstab`` has below the stack, except ``noauto`` entries.
``preCheckpoint/50-openrc-deptree``
   Removes the saved dependency cache of OpenRC if it is damaged, e.g.
   because the upper stage was full. Otherwise the next boot could come up
   without services.


Other file systems below a stack
================================

A file system mounted below a stack, also a bind mount, hides a part of it.
``commit.fs`` decides what goes into the new generation:

``one`` (default)
   The stack itself, including what the other file system hides.
``cross``
   What you see: the content of the other file system instead of what it hides.

``stst commit`` and ``stst init`` take ``--one-fs`` or ``--cross-fs`` (also
``--one-filesystem``, ``--cross-filesystem``) for a single case::

   # stst commit portage --cross-fs

Either way, stst unmounts these file systems together with the stack and prints
their names. After ``stst commit`` and ``stst discard``, only those in
``/etc/fstab`` come back (hook ``postMount/50-fstab``).

* Changes in the other file system do not count as changes of the stack: with
  ``cross``, use ``--force`` to commit them.
* With ``cross``, a ``preUmount`` hook must not unmount them.
* Another stst stack below is not unmounted; stst refuses to go on and names the
  command. Its changes are yours to commit or discard, also in ``preUmount``.


Options
=======

+--------------------+------------------------------------------------------+
| Option             | Meaning                                              |
+====================+======================================================+
| ``name``           | name of the stack; default derived from the mount    |
|                    | point (``/usr/src`` becomes ``usr-src``)             |
+--------------------+------------------------------------------------------+
| ``store``          | store plugin: ``squashfs``, or ``plain`` for the     |
|                    | root stack                                           |
+--------------------+------------------------------------------------------+
| ``upper``          | ``tmpfs`` (default) or ``none`` (read-only stack)    |
+--------------------+------------------------------------------------------+
| ``upper.opts``     | list of tmpfs mount options, e.g. ``size=2g``;       |
|                    | merged with the default ``mode=0755``                |
+--------------------+------------------------------------------------------+
| ``commit``         | ``shutdown`` (default) or ``manual``                 |
+--------------------+------------------------------------------------------+
| ``commit.fs``      | ``one`` (default) or ``cross``: other file systems   |
|                    | below the stack, see above                           |
+--------------------+------------------------------------------------------+
| ``keep``           | generations to keep (default 1)                      |
+--------------------+------------------------------------------------------+
| ``gc``             | ``auto`` (default) or ``manual``                     |
+--------------------+------------------------------------------------------+
| ``validate``       | ``build`` (default), ``mount`` or ``manual``         |
+--------------------+------------------------------------------------------+
| ``onerror``        | ``ro`` (default: read-only stack with a warning) or  |
|                    | ``fail``                                             |
+--------------------+------------------------------------------------------+
| ``busy``           | look for users of the stack before unmounting it:    |
|                    | ``proc`` (default) or ``none`` (only ``umount``      |
|                    | tells)                                               |
+--------------------+------------------------------------------------------+
| ``lower``          | where the generation is mounted (default: the mount  |
|                    | point itself)                                        |
+--------------------+------------------------------------------------------+
| ``upper.path``     | where the upper lives (default                       |
|                    | ``/run/stst/<name>/rw``)                             |
+--------------------+------------------------------------------------------+
| ``squashfs.comp``  | compressor for mksquashfs (default ``xz``)           |
+--------------------+------------------------------------------------------+
| ``squashfs.opts``  | list of further mksquashfs arguments; a value that   |
|                    | is set, also an empty one, replaces the default      |
+--------------------+------------------------------------------------------+
| ``fsck``           | check of the root file system before the root stack  |
|                    | is built: ``auto`` (default), ``force`` or ``off``   |
|                    | (see ``doc/rootfs.rst``)                             |
+--------------------+------------------------------------------------------+
| ``delta.format``   | format of the checkpoints of the root stack; only    |
|                    | ``squashfs`` (default) so far                        |
+--------------------+------------------------------------------------------+
| ``fold.checksum``  | fold of the root stack compares the contents of:     |
|                    | ``auto`` (default) the files in the checkpoints,     |
|                    | ``on`` all files, ``off`` none (see ``rootfs.rst``)  |
+--------------------+------------------------------------------------------+
| ``ovl.opts``       | list of OverlayFS options; merged with the default   |
|                    | ``redirect_dir=off``, ``metacopy=off``,              |
|                    | ``index=off``                                        |
+--------------------+------------------------------------------------------+
| ``signal.owner``   | owner of valid signal files, or ``any`` (default     |
|                    | ``root``)                                            |
+--------------------+------------------------------------------------------+
| ``progress``       | progress bar while building: ``auto`` (default, on a |
|                    | terminal), ``on`` or ``off``                         |
+--------------------+------------------------------------------------------+

List values separate their elements with a vertical bar, because commas
and spaces are taken by fstab: ``squashfs.opts=-b|1M|-no-xattrs``
becomes the arguments ``-b 1M -no-xattrs``, ``upper.opts=size=2g|mode=0700``
the mount options ``size=2g,mode=0700``. Quote the option string in the
shell: ``mount -o '...'``. In conf.d, an option ``foo.bar`` is the
variable ``STST_FOO_BAR``.


Troubleshooting
===============

The stack is mounted read-only only
   The upper or the overlay could not be mounted; the generation is
   visible read-only (``onerror=ro``). Fix the cause and mount again,
   the remaining steps are taken.

"No valid current generation"
   The store has no usable ``current`` pointer. ``stst info`` lists
   pointers and generations; nothing is changed automatically.

"is in use"
   A process uses the stack. stst names it and how: an open file (``file``), a
   working directory (``cwd``), a root (``root``) or a running program or
   library (``mapped``). Stop it, e.g. in a ``preUmount`` hook, and try again;
   nothing is committed or lost::

      * Checking /usr/src for users ...
      * /usr/src is in use
        [ !! ]
      *   process 8777 (bash): cwd

   If only ``umount`` complains, the search has missed the user: a unix socket
   or a loop device in the stack, or a process that has just come.

"The overlay ... is not mounted, but the upper stage holds changes"
   See the warning in `Unmounting`_.


Migration from squash_kernel
============================

Existing images can be taken over as generation 1 without packing them
again::

   rc-service squash_kernel stop
   rc-update del squash_kernel boot
   mkdir -p /var/lib/stst/kernel-src/gen
   mv /var/cache/sqfs/kernel-src.sqfs /var/lib/stst/kernel-src/gen/00001.sqfs
   cd /var/lib/stst/kernel-src
   ln -s gen/00001.sqfs current
   ln -s gen/00001.sqfs valid
   sync
   unsquashfs -s gen/00001.sqfs
   rm -f /var/cache/sqfs/kernel-src.current.sqfs /var/cache/sqfs/kernel-src.old.sqfs

Then configure the stack as shown above. To keep the old location, use
``STST_SOURCE=/var/cache/sqfs/kernel-src`` or
``STST_STOREDIR=/var/cache/sqfs``.
