# shellcheck shell=sh
# stackStore is set by the core.
# shellcheck disable=SC2154
#
# stst - store plugin "plain"
#
# The store is an ordinary directory tree, e.g. the root file system
# itself. There is exactly one generation, the tree as it is, with the id
# "plain"; there are no pointers and no generation files.
#
# Commit: a plain store is changed in place by a fold (lib/stst/root.sh,
# lib/stst/delta.sh): checkpoint at shutdown, fold at the next boot, with
# the store read-write only for these two steps (doc/design.rst, "Commit
# des Root-Stapels").
#
# SPDX-License-Identifier: GPL-2.0-only

store_plain_caps() {
	echo inplace
}

store_plain_genList() {
	return 0
}

store_plain_genParts() {
	return 0
}

# store_plain_genFile <gen>: the tree itself.
store_plain_genFile() {
	printf '%s\n' "$stackStore"
}

store_plain_genBuild() {
	eerror "A plain store is not committed while it runs: the root stack saves a checkpoint at shutdown"
	eerror "(commit=shutdown, stst commit / or /.stst-commit-once) and folds it at the next boot"
	return 1
}

# store_plain_genMount <gen> <target>: bind the tree read-only.
store_plain_genMount() {
	# -n: at boot, / is read-only and /run is not there yet.
	mount -n --bind "$stackStore" "$2" || return 1
	mount -n -o remount,bind,ro "$2" || {
		umount "$2"
		return 1
	}
}
