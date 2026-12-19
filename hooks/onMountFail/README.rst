onMountFail
===========

Runs if a stack could not be mounted at all. Not for the root stack.

Use it for a notification. At boot, the network is usually not up yet.

Access: nothing is mounted; ``$STST_SOURCE`` may be missing, too.

See ``../README.rst`` for the environment and the order of all hooks.
