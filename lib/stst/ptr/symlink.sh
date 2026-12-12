# shellcheck shell=sh
#
# stst - pointer plugin "symlink"
#
# Pointers are relative symlinks in the store, e.g. current ->
# gen/00043.sqfs. They are changed by rename only: new symlink under a
# temporary name, then mv onto the pointer name, then sync. The store
# plugin provides the relative path of a generation (genRel).
#
# If the old pointer refers to a directory, mv would move the new symlink
# into it; that case needs "mv -T". busybox supports -T only in versions
# newer than the one in Alpine 3.12 (1.31). For image generations (files)
# a plain mv is sufficient; it replaces the symlink itself by rename(2).
#
# SPDX-License-Identifier: GPL-2.0-only

ptr_symlink_caps() {
	echo symlink
}

# ptr_symlink_get <store> <name>
#
# Prints the generation id the pointer refers to. Whether the generation
# exists is checked by the core. Exit code 1 if the pointer is missing or
# not a symlink.
ptr_symlink_get() {
	local link target base
	link=$1/$2
	[ -L "$link" ] || return 1
	target=$(readlink "$link") || return 1
	base=${target##*/}
	base=${base%%.*}
	[ -n "$base" ] || return 1
	printf '%s\n' "$base"
}

# ptr_symlink_set <store> <name> <gen>
ptr_symlink_set() {
	local rel tmp
	rel=$(storeCall genRel "$3") || return 1
	tmp=$1/.$2.tmp
	rm -f "$tmp" || return 1
	ln -s "$rel" "$tmp" || return 1
	faultPoint "ptrLink.$2"
	if [ -d "$1/$2" ]; then
		mv -f -T "$tmp" "$1/$2" || return 1
	else
		mv -f "$tmp" "$1/$2" || return 1
	fi
	sync
}

# ptr_symlink_del <store> <name>
ptr_symlink_del() {
	rm -f "$1/$2" || return 1
	sync
}

# ptr_symlink_clean <store>
#
# Removes temporary symlinks left by aborted pointer changes.
ptr_symlink_clean() {
	local f
	for f in "$1"/.*.tmp; do
		[ -L "$f" ] || continue
		rm -f "$f" || return 1
	done
	return 0
}
