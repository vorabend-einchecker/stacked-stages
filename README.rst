=========================
stacked-stages (``stst``)
=========================

*Easy-to-manage, power-loss-safe root and data filesystems for Linux –
with optional compression and optional speedup.*

.. warning::

   **Under development, not released yet.** The interface is not stable,
   in particular the configuration: options, kernel parameters, defaults
   and file formats can change in incompatible ways at any time, without a
   transition period. Field tests are still to come. Read the commit
   messages before you update, and keep a backup.

Status
======

* Subtrees such as ``/usr/src``: SquashFS generations with a tmpfs upper,
  from ``fstab`` or as OpenRC service (`doc/usage.rst <doc/usage.rst>`_).
* Root filesystem: overlay with a tmpfs upper, commit at shutdown, check of
  the filesystem at boot (`doc/rootfs.rst <doc/rootfs.rst>`_).
* Tested on Alpine Linux, in a virtual machine (simulated power losses,
  damaged filesystems) and on a Raspberry Pi. The root filesystem is not
  tested on Gentoo yet.
* The design document is written in German:
  `doc/design.rst <doc/design.rst>`_.

Idea
====

``stst`` stacks a directory tree – up to the root filesystem – from
*stages*:

* an immutable **generation** at the bottom (SquashFS, EROFS, a plain
  directory tree or the filesystem itself),
* optional **delta stages** in between,
* a **working stage** on top (tmpfs, zram or a persistent directory) that
  receives all writes.

A **commit** turns the merged view into a new generation atomically.
Without a commit, the system falls back to the last generation after a
reboot or a power loss. Maintenance never writes into the valid
generation, and every step leaves a consistent, bootable state behind.

OverlayFS does the stacking; ``stst`` takes care of generations,
pointers, commits, crash safety and the boot integration.

Target platforms
================

* Linux only (OverlayFS, loop devices, ``pivot_root``).
* POSIX shell: runs under busybox ash and dash, no bash required.
* OpenRC as the reference init system (Alpine, Gentoo); systemd is not
  ruled out, but not planned for the first stages.
* Embedded systems such as the Raspberry Pi as well as servers.

Repository layout
=================

::

   doc/          user guides, demo and design document
   openrc/       OpenRC services
   sbin/stst     multicall frontend: stst, mount.stst, umount.stst, stst-init
   lib/stst/     core library and plugins (store/, upper/, ptr/, fsck/,
                 busy/)
   hooks/        hooks installed by make install
   examples/     example configuration
   test/         test runner and tests, test/power/: virtual machine

Installation and use
====================

::

   make install        # /sbin/stst, mount.stst, umount.stst, /usr/lib/stst,
                       # /etc/init.d/stst, stst-shutdown, stst-checkpoint,
                       # stst-fsck

A stack is managed either by mount or by OpenRC:

Managed by mount
   An ``stst`` line in ``/etc/fstab`` (or ``mount -t stst -o ...``)::

      %stst/kernel-src /usr/src stst name=kernel-src,store=squashfs,commit=shutdown 0 0

   ``%stst/kernel-src`` is the store ``/var/lib/stst/kernel-src``.
   ``stst init kernel-src`` creates the first generation from
   ``/usr/src``; afterwards ``mount /usr/src`` mounts the stack and
   ``umount.stst /usr/src`` unmounts it.

Managed by OpenRC
   A service per stack, configured in ``/etc/conf.d/stst.<name>``
   (see ``examples/conf.d/stst.kernel-src``)::

      ln -s stst /etc/init.d/stst.kernel-src
      rc-service stst.kernel-src init      # init_clear empties the tree
      rc-service stst.kernel-src start
      rc-service stst.kernel-src describe  # commands with help texts

``stst info|commit|discard|validate|gc <stack>`` work for both. See
`doc/usage.rst <doc/usage.rst>`_ for the full guide with examples,
signal files and options.

The root file system as a stack (``init=/sbin/stst-init``) is described
in `doc/rootfs.rst <doc/rootfs.rst>`_.

To try it all out step by step, from a small stack to throw away to pulling
the plug: `doc/demo_en.rst <doc/demo_en.rst>`_ (auf Deutsch:
`doc/demo_de.rst <doc/demo_de.rst>`_).

Running the tests
=================

::

   sh test/run.sh                          # with /bin/sh
   sudo sh test/run.sh                     # including mount tests
   STST_SHELL=dash sh test/run.sh
   STST_SHELL="busybox ash" sh test/run.sh

``STST_FAULT=<step>`` aborts at a named step of a transaction; the crash
tests are built on this. Power losses and damaged filesystems are tested
in a virtual machine, see `test/power/README.rst <test/power/README.rst>`_.

License
=======

GPL-2.0-only, see `LICENSE <LICENSE>`_. Parts of ``stst`` derive from
earlier, unpublished OpenRC scripts, which were inspired by
``squash_portage`` by Mathias Laurin and Weedy.
