preDiscard
==========

Runs before the changes in a stack are thrown away: with ``stst discard``, and
when a stack with changes is unmounted without a commit. Not for the root
stack.

The changes are still visible below ``$STST_TARGET``: the last chance to save
them.

Access: the stack at ``$STST_TARGET``. What you write there is thrown away, too.

See ``../README.rst`` for the environment and the order of all hooks.
