postUmount
==========

Runs after a stack is unmounted, when its store is not needed any more. Not
for the root stack.

Use it to undo what ``preMount`` did, e.g. to lock an encrypted device. With
``stst commit`` and ``stst discard``, ``preMount`` follows.

See ``../README.rst`` for the environment and the order of all hooks.
