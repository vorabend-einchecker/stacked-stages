postMount
=========

Runs after a stack is mounted completely. Not for the root stack.

Use it for mounts inside the stack or to start what needs it. After ``stst
commit`` and ``stst discard``, which unmount the stack and mount it again,
``$STST_ACTION`` is ``commit`` or ``discard``.

``50-fstab`` mounts the file systems again that belong below the stack
according to ``/etc/fstab``, after ``commit`` and ``discard`` only.

Access: the stack at ``$STST_TARGET``, read and write.

See ``../README.rst`` for the environment and the order of all hooks.
