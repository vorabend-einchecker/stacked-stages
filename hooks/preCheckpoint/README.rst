preCheckpoint
=============

The executable files in this directory run before the changes of the root
stack are saved, in the order of their names. For all other stacks see
``../preCommit``.

When
   At shutdown, whenever a commit is due, also without any changes so far.
   Nearly all services are stopped and all other processes are killed; the
   file systems are still mounted.
Effect
   What a hook creates or removes in ``/`` becomes part of the commit. The
   next boot folds it into the root file system.
Exit code
   Anything but 0 prevents the commit. ALL CHANGES SINCE THE LAST BOOT ARE
   LOST then.
Environment
   ``STST_HOOK``, ``STST_NAME``, ``STST_SOURCE``, ``STST_TARGET``,
   ``STST_OPTIONS``.
File names
   Only letters, digits, ``-`` and ``_``, e.g. ``50-clean``. Others are
   skipped, like this file.
