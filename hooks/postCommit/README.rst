postCommit
==========

Runs after every requested commit, whatever came of it. Not for the root
stack.

``$STST_RESULT`` is ``new``, ``unchanged`` (no changes, nothing built) or
``failed``. ``$STST_GEN_FILE`` is the image of the current generation, e.g. for
a backup. The stack waits until the hook is done.

Access: the committed content at ``$STST_VIEW``, not at ``$STST_TARGET``. The
stack is unmounted there already, and the directory shows something else, e.g.
the old generation. The view has advantages:

* Only stst and this hook know it. Nobody else changes the files while you read
  them.
* It is read-only. The generation is already built, so a change would be lost;
  you get an error instead. File systems shown with ``commit.fs=cross`` stay
  writable.
* With ``STST_RESULT=failed`` it shows the changes that could not be committed.
  Afterwards stst puts the stack back, writable, with these changes.

Do not leave a process behind that uses the view. stst would warn and detach
the view, and the memory of the upper stage stays occupied until the process
ends.

See ``../README.rst`` for the environment and the order of all hooks.
