Hooks
=====

stst runs the executable files in these directories at fixed points, in the
order of their names. They run for all stacks; check ``$STST_NAME`` if yours is
for one of them.

* A hook cannot stop anything. If it fails, stst prints a warning and goes on.
* Names consist of letters, digits, ``-`` and ``_``, e.g. ``50-clean``. Files
  with other names are skipped.
* Do not call ``stst``, ``mount`` or ``umount`` for the stack the hook runs for.

Order
-----

Mounting:

* ``preMount``
* the stack is mounted
* ``postMount``, ``onDegraded`` or ``onMountFail``

Unmounting:

* ``preUmount``
* ``preDiscard``, if there are changes and no commit is requested
* if a commit is requested: ``preCommit`` (with changes or ``--force``), the
  commit, ``postCommit``
* the stack is unmounted
* ``postUmount``

``stst commit`` and ``stst discard`` unmount the stack and mount it again, with
all these hooks. The root stack has only ``preCheckpoint``, at shutdown.

Environment
-----------

``STST_HOOK``
   name of the hook
``STST_ACTION``
   ``mount``, ``umount``, ``commit``, ``discard`` or ``checkpoint``
``STST_NAME``, ``STST_SOURCE``, ``STST_TARGET``, ``STST_OPTIONS``
   the stack: name, store, mount point, options
``STST_GEN``, ``STST_GEN_FILE``
   current generation and its image; empty if there is none, or if the store
   is not available
``STST_GEN_OLD``
   when unmounting: the generation that was mounted
``STST_RESULT``
   ``new``, ``unchanged`` or ``failed`` after a requested commit, otherwise
   ``none``; empty with ``mount``
``STST_DISCARDED``
   ``yes`` in ``postUmount`` if changes were thrown away, otherwise ``no``;
   empty with ``mount``
