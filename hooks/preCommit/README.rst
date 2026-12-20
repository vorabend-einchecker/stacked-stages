preCommit
=========

Runs before a new generation is built, if there are changes or with
``--force``. Not for the root stack (see ``../preCheckpoint``).

What a hook creates or removes below ``$STST_TARGET`` becomes part of the
commit, e.g. to clean up build files.

See ``../README.rst`` for the environment and the order of all hooks.
