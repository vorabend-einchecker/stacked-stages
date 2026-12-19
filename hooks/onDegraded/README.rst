onDegraded
==========

Runs if only the read-only generation of a stack could be mounted, without
the upper stage. Not for the root stack.

Use it for a notification. At boot, the network is usually not up yet.

Access: the generation at ``$STST_TARGET``, read-only.

See ``../README.rst`` for the environment and the order of all hooks.
