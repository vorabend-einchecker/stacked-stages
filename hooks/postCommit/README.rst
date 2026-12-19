postCommit
==========

Runs after every requested commit, whatever came of it. Not for the root
stack.

``$STST_RESULT`` is ``new``, ``unchanged`` (no changes, nothing built) or
``failed``. ``$STST_GEN_FILE`` is the image of the current generation, e.g. for
a backup. The stack waits until the hook is done.

See ``../README.rst`` for the environment and the order of all hooks.
