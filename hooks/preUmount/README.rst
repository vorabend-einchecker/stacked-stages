preUmount
=========

Runs first when a stack is to be unmounted, also for ``stst commit`` and
``stst discard`` (see ``$STST_ACTION``). Not for the root stack.

Use it to stop what uses the stack (stst checks that afterwards), or to unmount another stst stack below
it. stst unmounts other file systems below the stack itself. If the operation
is refused later, e.g. because the stack is in use, the stack stays mounted,
and nothing undoes what the hook did.

Access: the stack at ``$STST_TARGET``, read and write.

See ``../README.rst`` for the environment and the order of all hooks.
