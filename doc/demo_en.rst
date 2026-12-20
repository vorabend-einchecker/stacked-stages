================
stst – A demo
================

This tour shows what stst can do, with commands to type and the result to
expect. It starts with a small stack that you can throw away, and ends with the
root file system of the machine, up to pulling the plug.

The background is in `usage.rst <usage.rst>`_ (stacks in general) and
`rootfs.rst <rootfs.rst>`_ (the root stack). Deutsche Fassung:
`demo_de.rst <demo_de.rst>`_.

.. contents::
   :local:
   :depth: 2


Preparation
===========

You need a Linux system with OpenRC, e.g. Alpine or Gentoo, and a root shell.
For the second part, take a machine that you can afford to reinstall, with
access to its console.

Install the tools, here on Alpine::

   apk add git make squashfs-tools rsync

Then stst::

   git clone https://github.com/vorabend-einchecker/stacked-stages
   cd stacked-stages
   make install


A stack to throw away
=====================

Everything happens in ``/root/t``. Stay in the same shell: the commands use the
variable ``T``.

Create and mount it
-------------------

::

   T=/root/t
   mkdir -p $T/tree/sub $T/ext
   echo A >$T/tree/file
   echo hidden >$T/tree/sub/hidden
   echo foreign >$T/ext/foreign
   stst init -o name=t,store=squashfs $T/store $T/tree
   mount.stst $T/store $T/tree -o name=t,store=squashfs
   stst info t

``$T/tree`` now consists of a compressed, read-only generation and an upper
stage in the RAM that takes all changes.

Commit and discard
------------------

::

   echo new >$T/tree/new
   stst commit t
   echo oops >$T/tree/file
   stst discard t
   cat $T/tree/new $T/tree/file

Expected: ``new`` and ``A``. The commit built generation ``00002``; the second
change is gone.

In use
------

::

   exec 9<$T/tree/file
   echo x >$T/tree/x
   stst commit t; echo $?
   exec 9<&-
   stst commit t; echo $?

Expected: first "is in use" and 1, nothing is committed, and ``x`` is still
there. After the file is closed, 0 and a new generation.

Another file system below the stack
-----------------------------------

A bind mount hides a part of the stack. Which of the two goes into the new
generation? By default the content of the stack::

   mount --bind $T/ext $T/tree/sub
   stst commit t --force
   ls $T/tree/sub

Expected: ``hidden``. stst has unmounted the bind mount and says so.

With ``--cross-fs``, what you see::

   mount --bind $T/ext $T/tree/sub
   stst commit t --cross-fs --force
   ls $T/tree/sub

Expected: ``foreign``, although nothing is mounted there any more.

Hooks
-----

Your own programs run at fixed points. This one writes down what it learns::

   for h in preMount postMount preUmount preDiscard preCommit postCommit postUmount; do
     f=/etc/stst/hooks/$h/99-demo
     printf '%s\n' '#!/bin/sh' 'env | grep ^STST_ | sort >>/tmp/stst-demo.log' 'echo >>/tmp/stst-demo.log' >$f
     chmod +x $f
   done
   echo y >$T/tree/y; stst commit t
   echo z >$T/tree/z; stst discard t
   cat /tmp/stst-demo.log

Expected: the order described in ``/etc/stst/hooks/README.rst``, with the old and
the new generation, the result of the commit and more.

Clean up
--------

::

   umount.stst $T/tree
   rm /etc/stst/hooks/*/99-demo /tmp/stst-demo.log
   mount | grep /root/t

Only if nothing is mounted there any more::

   rm -r /root/t


The root stack
==============

Now the same for ``/``: the root file system stays read-only, all changes go to
the RAM. An orderly shutdown saves them, the next boot writes them into the
root file system.

Set it up
---------

The system still runs without a root stack here, so the changes are permanent.
Enable the services::

   rc-update add stst-shutdown shutdown
   rc-update add stst-checkpoint shutdown
   rc-update add stst-fsck boot
   rc-update -u

Make a copy of the kernel command line, then add this to it, on the same line
as the rest (Raspberry Pi: ``cmdline.txt`` on the boot partition)::

   init=/sbin/stst-init stst.root=store=plain stst.mode=stacked

Reboot and look::

   stst info /
   dmesg | grep stst-init
   touch /.stst-mnt/lower/x

Expected: The stack is mounted, and the last command fails: the real root file
system is read-only.

Is there enough room in it? ::

   df -h /.stst-mnt/lower /.stst-mnt/rw

Every commit needs free space in ``lower``, for the compressed checkpoint and the
changed files at the same time. With twice the total size of ``rw`` free, you are
on the safe side even if the upper stage is full. For the test `A full upper
stage`_ below, a little more than the total size of ``rw`` is enough: it writes
zeros, and their checkpoint is tiny.

.. important::

   The way back: ``stst.mode=maint`` boots directly on the root file system, for
   upgrades of the kernel and other maintenance. ``stst=off`` switches stst off
   in an emergency. Both are values on the kernel command line. If it lies on
   the root file system itself and not on a boot partition, a change made in
   ``stacked`` reaches the boot loader one boot later.

Changes survive a reboot
------------------------

::

   echo hello >/etc/stst-demo
   reboot

Watch the console: at shutdown the changes are saved as a checkpoint, at boot
they are folded into the root file system. Expected::

   cat /etc/stst-demo /.stst-mnt/lower/etc/stst-demo

``hello``, twice.

Same size, same time
--------------------

A change that size and time do not show, e.g. because the clock was wrong::

   echo 1111 >/etc/stst-demo; touch -d '2020-01-01 00:00:00' /etc/stst-demo; reboot

After the boot::

   echo 2222 >/etc/stst-demo; touch -d '2020-01-01 00:00:00' /etc/stst-demo; reboot

Expected: ``cat /etc/stst-demo`` shows ``2222``.

Switch the commit off
---------------------

A signal file prevents every commit until it is removed. It needs a commit
itself, so request one::

   touch /.stst-nocommit-always; stst commit /; reboot

After the boot, a change that will not survive::

   echo gone >/etc/stst-demo2; reboot

Expected: ``/etc/stst-demo2`` does not exist. Back to normal::

   rm /.stst-nocommit-always; reboot

The files ``/.stst-nocommit-once`` and ``/.stst-commit-once`` act for one
shutdown only.

A full upper stage
------------------

Only with access to the console. What happens if the RAM for the changes is
full? First compare the sizes: the root file system (``lower``) needs more free
space than the upper stage (``rw``) has in total, because the next boot writes the
file there::

   df -h /.stst-mnt/lower /.stst-mnt/rw

Then, without ``bs=``: with large blocks, ``dd`` may leave some space free::

   dd if=/dev/zero of=/fill
   df /

Expected: no space available. Then::

   reboot

Expected: The system comes up with all
services. OpenRC could not save its dependency cache completely; the hook
``50-openrc-deptree`` has noticed that and removed the damaged file. Other
files written during the shutdown may be truncated. Afterwards::

   rm /fill; reboot


Pull the plug
=============

This is what stst is made for. A power loss can damage the medium itself,
especially a cheap SD card; no file system can prevent that.

While the system runs
   ::

      echo lost >/etc/stst-demo3

   Wait a minute, then cut the power. Expected: The system boots normally.
   ``/etc/stst-demo3`` is gone, like all changes since the last boot.
During the shutdown
   Change a file, ``reboot``, and cut the power while the checkpoint is written.
   Expected: either the old or the new state, nothing in between.
During the boot
   The same while the checkpoint is folded into the root file system. Expected:
   The next boot starts the fold again and finishes it.


Undo everything
===============

Remove the files of the demo and reboot, so that this is committed::

   rm -f /etc/stst-demo*
   reboot

To keep the root stack, you are done. Otherwise boot with ``stst.mode=maint``,
disable the services and restore the old kernel command line::

   rc-update del stst-shutdown shutdown
   rc-update del stst-checkpoint shutdown
   rc-update del stst-fsck boot
