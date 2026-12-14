# shellcheck shell=sh
#
# stst - deltas: checkpoint of an upper layer and fold into a tree
#
# A delta is an upper layer of OverlayFS saved as it is, with whiteouts
# (character device 0/0) and opaque directories (trusted.overlay.opaque=y).
# delta.format=squashfs is the only format so far: mksquashfs keeps device
# files and all xattrs, and OverlayFS evaluates both from a squashfs
# layer, so a delta can also be stacked as a lower layer.
#
# The fold applies a delta to a tree in place (doc/design.rst, "Commit des
# Root-Stapels"). It is not atomic, but every rule can be repeated: after
# a crash, the same delta is simply folded again. Files are written below
# a temporary directory on the same file system and renamed into place, so
# that a name is replaced (like an OverlayFS copy-up), never an inode
# rewritten. getfattr and setfattr (package attr) are required: busybox
# has no xattr tools, and the xattrs of a delta are applied at the end in
# one go.
#
# Names with a newline are not supported.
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

# deltaIsWhiteout <path>
deltaIsWhiteout() {
	[ -c "$1" ] && [ ! -L "$1" ] && [ "$(stat -c %t:%T "$1")" = 0:0 ]
}

# deltaUnescape: decode the octal escapes of getfattr (\ooo), one name per
# line.
deltaUnescape() {
	local line
	while IFS= read -r line; do
		# Doubling the backslash before each escape makes printf %b read
		# it as \0ooo.
		printf '%b\n' "$(printf '%s' "$line" | sed 's/\\\([0-7][0-7][0-7]\)/\\0\1/g')"
	done
}

# deltaXattrs <dump> <opaque> <restore>
#
# Splits a getfattr dump: <opaque> gets the decoded names of the opaque
# directories, <restore> the dump without trusted.overlay.* and without
# entries that have no other attributes, for setfattr --restore.
deltaXattrs() {
	awk -v opaque="$2" '
	function flush() {
		if (file != "" && attrs != "")
			printf "# file: %s\n%s\n", file, attrs
		file = ""; attrs = ""
	}
	/^# file: / { flush(); file = substr($0, 9); next }
	/^trusted\.overlay\.opaque="y"$/ { print file > opaque; next }
	/^trusted\.overlay\./ { next }
	/^$/ { next }
	{ attrs = attrs $0 "\n" }
	END { flush() }
	' "$1" >"$3.raw" || return 1
	: >>"$2"
	deltaUnescape <"$2" >"$2.names" && mv -f "$2.names" "$2" &&
		mv -f "$3.raw" "$3"
}

# deltaClear <dir>: remove the content of <dir>.
deltaClear() {
	local f
	for f in "$1"/* "$1"/.*; do
		case ${f##*/} in
		'.' | '..') continue ;;
		esac
		[ -e "$f" ] || [ -L "$f" ] || continue
		rm -rf "$f" || return 1
	done
}

# deltaMeta <src> <dst>: owner, mode and times of <src> for <dst>. The
# owner comes first, because chown clears set-id bits.
deltaMeta() {
	chown -h "$(stat -c %u:%g "$1")" "$2" || return 1
	[ -L "$2" ] && return 0
	chmod "$(stat -c %a "$1")" "$2" && touch -r "$1" "$2"
}

# deltaPlace <rel> <src> <dst> <tmp>: put one non-directory entry in
# place: write it to <tmp>/new, then rename it to <dst>/<rel>. Hard links
# within the delta stay hard links (list in <tmp>/links).
deltaPlace() {
	local rel s d t ino first kind major minor
	rel=$1
	s=$2/$1
	d=$3/$1
	t=$4/new
	rm -rf "$t"
	if [ -L "$s" ]; then
		ln -s "$(readlink "$s")" "$t" || return 1
	elif [ -f "$s" ]; then
		first=
		ino=
		if [ "$(stat -c %h "$s")" -gt 1 ]; then
			ino=$(stat -c %i "$s")
			first=$(awk -v i="$ino" '$1 == i { sub(/^[^ ]* /, ""); print; exit }' "$4/links")
		fi
		if [ -n "$first" ]; then
			ln "$3/$first" "$t" || return 1
		else
			cat "$s" >"$t" || return 1
			[ -n "$ino" ] && printf '%s %s\n' "$ino" "$rel" >>"$4/links"
		fi
	elif [ -c "$s" ] || [ -b "$s" ]; then
		kind=c
		[ -b "$s" ] && kind=b
		major=$(printf '%d' "0x$(stat -c %t "$s")")
		minor=$(printf '%d' "0x$(stat -c %T "$s")")
		mknod "$t" "$kind" "$major" "$minor" || return 1
	elif [ -p "$s" ]; then
		mkfifo "$t" || return 1
	else
		ewarn "Skipping $rel: unsupported file type"
		return 0
	fi
	deltaMeta "$s" "$t" || return 1
	# mv would move into a directory, also through a symlink: such a
	# target goes first. Everything else is replaced by rename.
	if [ -d "$d" ]; then
		if [ -L "$d" ]; then
			rm -f "$d" || return 1
		else
			rm -rf "$d" || return 1
		fi
	fi
	mv -f "$t" "$d"
}

# deltaApply <src> <dst> <tmp>
#
# Folds the delta mounted at <src> into the tree <dst>. <tmp> is an empty
# directory on the file system of <dst>. Order: entries top-down
# (whiteouts remove, opaque directories are emptied first), then the
# metadata of the directories bottom-up, then all xattrs.
deltaApply() {
	local src dst tmp rc
	src=$1
	dst=$2
	tmp=$3
	: >"$tmp/links" || return 1
	(cd "$src" && getfattr -R -d -h -m - . >"$tmp/dump" 2>/dev/null) || {
		eerror "getfattr failed (package attr installed?)"
		return 1
	}
	deltaXattrs "$tmp/dump" "$tmp/opaque" "$tmp/restore" || return 1

	(cd "$src" && find . -mindepth 1) | while IFS= read -r rel; do
		rel=${rel#./}
		s=$src/$rel
		d=$dst/$rel
		if deltaIsWhiteout "$s"; then
			rm -rf "$d" || exit 1
		elif [ -d "$s" ] && [ ! -L "$s" ]; then
			if [ -L "$d" ] || { [ -e "$d" ] && [ ! -d "$d" ]; }; then
				rm -f "$d" || exit 1
			fi
			if [ -d "$d" ] && grep -qxF -- "$rel" "$tmp/opaque"; then
				deltaClear "$d" || exit 1
			fi
			[ -d "$d" ] || mkdir "$d" || exit 1
		else
			deltaPlace "$rel" "$src" "$dst" "$tmp" || exit 1
			# A crash here must end the whole process (exit 99 below).
			faultPoint foldEntry
			if [ "${STST_FAULT_FAIL:-}" = foldEntry ]; then
				eerror "Fault injected: fold fails at $rel"
				exit 1
			fi
		fi
	done
	rc=$?
	[ $rc -eq 99 ] && exit 99
	[ $rc -eq 0 ] || return 1

	(cd "$src" && find . -mindepth 1 -depth -type d) | while IFS= read -r rel; do
		rel=${rel#./}
		deltaMeta "$src/$rel" "$dst/$rel" || exit 1
	done || return 1
	if [ -s "$tmp/restore" ]; then
		(cd "$dst" && setfattr -h --restore="$tmp/restore") || return 1
	fi
	rm -f "$tmp/links" "$tmp/dump" "$tmp/opaque" "$tmp/restore"
}
