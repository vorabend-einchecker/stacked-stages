# shellcheck shell=sh
#
# stst - fsck plugin "default"
#
# Used for every file system type without a plugin of its own. It works
# like the fsck service of OpenRC on the root file system: fsck.<type>
# checks the file system while it is mounted read-only, and the exit codes
# have their usual meaning (see fsckEval in lib/stst/fsck.sh).
#
# Contract of the fsck plugins:
#
#   fsck_<plugin>_caps      "mounted": the file system can be checked while
#                           it is mounted read-only. "detached": stst
#                           unmounts it for the check.
#   fsck_<plugin>_command <type> <mode>
#                           prints the command without the device; <mode> is
#                           auto or force. Words are split at blanks.
#   fsck_<plugin>_result <exit code>
#                           prints the exit code in its usual meaning.
#
# SPDX-License-Identifier: GPL-2.0-only

fsck_default_caps() {
	echo mounted
}

fsck_default_command() {
	case $2 in
	force) printf 'fsck.%s -p -f\n' "$1" ;;
	*) printf 'fsck.%s -p\n' "$1" ;;
	esac
}

fsck_default_result() {
	printf '%s\n' "$1"
}
