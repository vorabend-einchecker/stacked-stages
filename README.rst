=========================
stacked-stages (``stst``)
=========================

*Easy-to-manage, power-loss-safe root and data filesystems for Linux –
with optional compression and optional speedup.*

.. note::

   **Status: early development.** The first stage ("Fundament") covers
   SquashFS generations with a tmpfs upper for subtrees such as
   ``/usr/src``, managed by OpenRC. The root filesystem is not supported
   yet. The design document is written in German:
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

   doc/          design document
   sbin/stst     multicall frontend: stst, mount.stst, umount.stst, stst-init
   lib/stst/     core library and plugins (store/, upper/, ptr/)
   test/         test runner and tests

Installation and use
====================

::

   make install                      # /sbin/stst, /usr/lib/stst, /etc/init.d/stst
   cp examples/conf.d/stst.kernel-src /etc/conf.d/
   ln -s stst /etc/init.d/stst.kernel-src
   stst init kernel-src              # first generation from /usr/src
                                     # (--clear empties /usr/src afterwards)
   rc-service stst.kernel-src start
   stst status kernel-src
   rc-service stst.kernel-src commit # or: stst commit kernel-src

A stack is configured in ``/etc/conf.d/stst.<name>`` or as an ``stst``
line in ``/etc/fstab``; ``/etc/conf.d/stst`` holds defaults.

Running the tests
=================

::

   sh test/run.sh                          # with /bin/sh
   sudo sh test/run.sh                     # including mount tests
   STST_SHELL=dash sh test/run.sh
   STST_SHELL="busybox ash" sh test/run.sh

``STST_FAULT=<step>`` aborts at a named step of a transaction; the crash
tests are built on this.

License
=======

GPL-2.0-only, see `LICENSE <LICENSE>`_. Parts of ``stst`` derive from
earlier, unpublished OpenRC scripts, which were inspired by
``squash_portage`` by Mathias Laurin and Weedy.
