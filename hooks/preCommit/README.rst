preCommit
=========

The executable files in this directory run before a stack is committed, in
the order of their names. This applies to every stack except the root stack
(see ``../preCheckpoint``).

When
   Whenever a commit is due, at shutdown, with ``umount.stst`` or
   ``stst commit``, also without any changes so far. The stack is still
   mounted, and nobody uses it.
Effect
   What a hook creates or removes below ``$STST_TARGET`` becomes part of the
   commit, e.g. to clean up build files.
Exit code
   Anything but 0 prevents the commit. The stack stays mounted with its
   changes; they are lost if the system goes down.
Environment
   ``STST_HOOK``, ``STST_NAME``, ``STST_SOURCE``, ``STST_TARGET``,
   ``STST_OPTIONS``. The hooks run for all stacks; check ``$STST_NAME`` if
   yours is for one of them.
File names
   Only letters, digits, ``-`` and ``_``, e.g. ``50-clean``. Others are
   skipped, like this file.
