# shellcheck shell=sh
# stackName and stackUpperPath are set by the core.
# shellcheck disable=SC2154
#
# stst - upper plugin "tmpfs"
#
# Volatile working stage in RAM. stst mounts its own tmpfs at
# stackUpperPath, containing upper/ and work/ plus the file base with the
# generation the content refers to.
#
# Configuration:
#   STST_UPPER_OPTS   mount options of the tmpfs as a list, e.g. "size=2g"
#                     (option upper.opts); merged key by key with the
#                     default from defaults.sh
#
# SPDX-License-Identifier: GPL-2.0-only

upper_tmpfs_caps() {
	echo volatile
}

# upper_tmpfs_describe: short description for messages.
upper_tmpfs_describe() {
	printf 'tmpfs (%s) at %s\n' "$(coreListCommas "$(coreOptValue upper.opts)")" \
		"$stackUpperPath"
}

# upper_tmpfs_mount <gen>
#
# Provides upper/ and work/. If the tmpfs already exists (repeated mount),
# it is reused as long as it belongs to the generation.
upper_tmpfs_mount() {
	local base
	if ! coreIsMountType "$stackUpperPath" tmpfs; then
		mkdir -p "$stackUpperPath" || return 1
		mount -t tmpfs -o "$(coreListCommas "$(coreOptValue upper.opts)")" \
			"stst-upper:$stackName" "$stackUpperPath" || return 1
	fi
	if [ -f "$stackUpperPath/base" ]; then
		base=$(cat "$stackUpperPath/base")
		if [ "$base" != "$1" ]; then
			eerror "Upper at $stackUpperPath belongs to generation $base, not $1"
			return 1
		fi
	else
		printf '%s\n' "$1" >"$stackUpperPath/base" || return 1
	fi
	mkdir -p "$stackUpperPath/upper" "$stackUpperPath/work"
}

# upper_tmpfs_dirs: upperdir and workdir, one per line.
upper_tmpfs_dirs() {
	printf '%s\n%s\n' "$stackUpperPath/upper" "$stackUpperPath/work"
}

# upper_tmpfs_isEmpty: succeeds if there are no changes.
upper_tmpfs_isEmpty() {
	local f
	for f in "$stackUpperPath"/upper/* "$stackUpperPath"/upper/.*; do
		case ${f##*/} in
		# .stst-mnt: mount points that stst-init creates in the root stack.
		# The -once signal files are requests, not changes.
		'.' | '..' | .stst-mnt | .stst-commit-once | .stst-nocommit-once) continue ;;
		esac
		[ -e "$f" ] || [ -L "$f" ] || continue
		return 1
	done
	return 0
}

# upper_tmpfs_discard: unmount the tmpfs, which discards its content.
upper_tmpfs_discard() {
	if coreIsMountType "$stackUpperPath" tmpfs; then
		umount "$stackUpperPath" || return 1
	fi
	rmdir "$stackUpperPath" 2>/dev/null
	return 0
}
