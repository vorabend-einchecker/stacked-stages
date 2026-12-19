preCheckpoint
=============

Runs before the changes of the root stack are saved at shutdown, also if there
are none so far. This is the only hook of the root stack.

Nearly all services are stopped and all other processes are killed; the file
systems are still mounted. What a hook creates or removes in ``/`` becomes
part of the commit. The next boot folds it into the root file system.

``50-openrc-deptree`` removes the saved dependency cache of OpenRC if it is
damaged, e.g. because the upper stage was full.

Access: the running system at ``/``, read and write.

See ``../README.rst`` for the environment and the order of all hooks.
