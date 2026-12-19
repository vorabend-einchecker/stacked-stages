preMount
========

Runs before a stack is mounted, before the first access to its store. Not for
the root stack.

Use it to prepare the store, e.g. to unlock an encrypted device.

Access: the store at ``$STST_SOURCE``. The stack is not there yet.

See ``../README.rst`` for the environment and the order of all hooks.
