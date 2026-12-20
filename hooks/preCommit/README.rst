preCommit
=========

Runs before a new generation is built, if there are changes or with
``--force``. Not for the root stack (see ``../preCheckpoint``).

What a hook creates or removes below ``$STST_TARGET`` becomes part of the
commit, e.g. to clean up build files.

Access: the stack at ``$STST_TARGET``, read and write. stst has checked that
nobody uses the stack. If somebody does afterwards, e.g. a process the hook has
left there, there is no commit, and the changes of the hook stay in the stack.

See ``../README.rst`` for the environment and the order of all hooks.
