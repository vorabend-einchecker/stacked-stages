# shellcheck shell=sh
#
# stst - deltas: checkpoint of an upper layer and fold into a tree
#
# A delta is an upper layer of OverlayFS saved as it is, with whiteouts
# and opaque directories. delta.format=squashfs is the only format so far:
# mksquashfs keeps device files and all xattrs, and OverlayFS evaluates
# whiteouts and opaque directories from a squashfs layer, so a delta can
# be stacked as a lower layer.
#
# The fold does not interpret a delta itself. OverlayFS shows the intended
# state as a read-only view (deltas over the tree), and rsync makes the
# tree equal to that view (doc/design.rst, "Commit des Root-Stapels").
# rsync changes only entries of the tree that the view hides, so the view
# stays valid while the tree below it changes. The fold is not atomic, but
# it can be repeated: after a crash, the next fold continues where the
# tree differs from the view.
#
# SPDX-License-Identifier: GPL-2.0-only

# deltaBuild <upperdir> <file> [<excluded name>...]
#
# Saves <upperdir> as squashfs <file>. Excluded names are top-level
# entries of <upperdir>. The caller takes care of .part, sync and rename.
deltaBuild() {
	local src dst comp
	src=$1
	dst=$2
	shift 2
	comp=$(coreOptValue squashfs.comp)
	rm -f "$dst"
	if [ $# -gt 0 ]; then
		coreMksquashfs "$src" "$dst" -noappend -no-progress -comp "$comp" -e "$@" >/dev/null
	else
		coreMksquashfs "$src" "$dst" -noappend -no-progress -comp "$comp" >/dev/null
	fi
}

# deltaFold <view> <tree> <tmp> [<rsync argument>...]
#
# Makes <tree> equal to the OverlayFS view <view>. <tmp> is a directory
# below <tree> (same mount, so that rsync replaces files by rename; a
# rename across two mounts of the same file system fails). Names /.stst-*
# belong to stst and are left alone. Further arguments go to rsync.
# $deltaRsync is the command to run as rsync (see rootFoldRsync); all paths
# are as that command sees them.
#
# The configuration:
#   -a -H -A -X      everything: hard links, ACLs, xattrs (OverlayFS hides
#                    its own trusted.overlay.* in the view)
#   --numeric-ids    owners as numbers, independent of /etc/passwd
#   --delete --force delete what the view hides, also directories
#   --temp-dir       new files are written there and renamed into place;
#                    leftovers of a crash stay out of the tree
#   --fsync          every file is on the medium before it is renamed into
#                    place. Without it, a power loss can leave files with
#                    the right name, size and time, but without content:
#                    the next boot may fail (shell, libc), and a repeated
#                    fold takes them for complete. Needs rsync 3.2.4.
#   -x               the view and the tree have no submounts; a safeguard
deltaRsync=rsync
deltaFsync=
deltaFold() {
	local view tree tmp
	view=$1
	tree=$2
	tmp=$3
	shift 3
	deltaFsync=--fsync
	# shellcheck disable=SC2086
	if ! $deltaRsync --help 2>/dev/null | grep -q -e --fsync; then
		ewarn "rsync without --fsync (older than 3.2.4): a power loss during the fold can damage files"
		deltaFsync=
	fi
	deltaRsyncRun "$tmp" -x --delete --force "$@" "$view/" "$tree/"
}

# deltaRsyncRun <tmp> <rsync argument>...: what both passes have in common.
# The -always signal files belong to the stack and are folded.
deltaRsyncRun() {
	local tmp
	tmp=$1
	shift
	# shellcheck disable=SC2086
	$deltaRsync $deltaFsync -aHAX --numeric-ids --temp-dir="$tmp" \
		--include='/.stst-commit-always' --include='/.stst-nocommit-always' \
		--exclude='/.stst-*' "$@"
}

# deltaFoldFiles <view> <tree> <tmp> <view here> <mounted delta>...
#
# Second pass, after deltaFold. rsync compares size and time there and
# misses a file that was changed without a change of both (squashfs keeps
# whole seconds only; a clock can go back after a power loss). This pass
# compares the contents, but only of the files in the deltas: all others
# the view shows from the tree itself. <view here> is <view> as seen by
# this shell; the first three paths are as $deltaRsync sees them.
deltaFoldFiles() {
	local view tree tmp here d
	view=$1
	tree=$2
	tmp=$3
	here=$4
	shift 4
	for d in "$@"; do
		deltaFiles "$here" "$d"
	done | deltaRsyncRun "$tmp" --checksum --from0 --files-from=- "$view/" "$tree/"
}

# deltaFiles <view> <mounted delta>: the regular files of the delta that the
# view shows under the same path, each ending with a null byte. A later
# delta may have removed a file, or replaced a directory above it by a file
# or a link; rsync would fail or follow the link.
deltaFiles() {
	(
		view=$(cd -P "$1" && pwd) && cd "$2" || exit 1
		# shellcheck disable=SC2016
		find . -type f -exec sh -c '
			view=$1
			shift
			for f in "$@"; do
				f=${f#.}
				dir=$view${f%/*}
				cd -P "$dir" 2>/dev/null && [ "$PWD" = "$dir" ] || continue
				[ -f "$view$f" ] && [ ! -L "$view$f" ] && printf "%s\0" "${f#/}"
			done' sh "$view" {} +
	)
}
