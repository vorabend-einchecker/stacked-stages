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
		mksquashfs "$src" "$dst" -noappend -no-progress -comp "$comp" -e "$@" >/dev/null
	else
		mksquashfs "$src" "$dst" -noappend -no-progress -comp "$comp" >/dev/null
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
deltaFold() {
	local view tree tmp fsync
	view=$1
	tree=$2
	tmp=$3
	shift 3
	fsync=--fsync
	# shellcheck disable=SC2086
	if ! $deltaRsync --help 2>/dev/null | grep -q -e --fsync; then
		ewarn "rsync without --fsync (older than 3.2.4): a power loss during the fold can damage files"
		fsync=
	fi
	# shellcheck disable=SC2086
	$deltaRsync $fsync -aHAXx --numeric-ids --delete --force \
		--temp-dir="$tmp" --exclude='/.stst-*' "$@" "$view/" "$tree/"
}
