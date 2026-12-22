# shellcheck shell=sh
# stackStore is set by the core.
# shellcheck disable=SC2154
#
# stst - store plugin "squashfs"
#
# Generations are SquashFS images at <store>/gen/NNNNN.sqfs; while being
# built they carry the working name NNNNN.sqfs.part. The store path is in
# stackStore.
#
# Configuration:
#   STST_SQUASHFS_COMP   compressor for mksquashfs (default: xz)
#   STST_SQUASHFS_OPTS   further mksquashfs arguments as a list, e.g.
#                        "-b|1M|-no-xattrs" (option squashfs.opts); set,
#                        also empty, it replaces the default
#
# SPDX-License-Identifier: GPL-2.0-only

store_squashfs_caps() {
	echo image
}

# store_squashfs_genRel <gen>: path of the generation relative to the store.
store_squashfs_genRel() {
	printf 'gen/%s.sqfs\n' "$1"
}

# store_squashfs_genFile <gen>: absolute path of the generation.
store_squashfs_genFile() {
	printf '%s/gen/%s.sqfs\n' "$stackStore" "$1"
}

# store_squashfs_genList: sealed generations, ascending.
store_squashfs_genList() {
	local f g
	for f in "$stackStore"/gen/*.sqfs; do
		[ -f "$f" ] || continue
		g=${f##*/}
		g=${g%.sqfs}
		coreGenIsId "$g" && printf '%s\n' "$g"
	done
	return 0
}

# store_squashfs_genParts: unsealed generations (working names).
store_squashfs_genParts() {
	local f g
	for f in "$stackStore"/gen/*.sqfs.part; do
		[ -e "$f" ] || continue
		g=${f##*/}
		g=${g%.sqfs.part}
		coreGenIsId "$g" && printf '%s\n' "$g"
	done
	return 0
}

# store_squashfs_quietOpt: "-quiet" if mksquashfs knows it (4.5 and
# later): progress bar without the statistics. Older versions print both.
store_squashfs_quietOpt() {
	if [ -z "${storeSquashfsQuiet+x}" ]; then
		storeSquashfsQuiet=
		mksquashfs -help 2>&1 | grep -q -- '-quiet' && storeSquashfsQuiet=-quiet
	fi
	printf '%s\n' "$storeSquashfsQuiet"
}

# store_squashfs_genBuild <view> <gen>
#
# Builds the image under its working name. With progress (coreProgressWanted)
# mksquashfs shows its progress bar on stdout; otherwise its output on
# stdout is discarded. Error messages (stderr) stay visible.
store_squashfs_genBuild() {
	local part
	part=$stackStore/gen/$2.sqfs.part
	[ -d "$1" ] || {
		eerror "View $1 is not a directory"
		return 1
	}
	mkdir -p "$stackStore/gen" || return 1
	rm -f "$part" || return 1
	# The option lists are split into argument words on purpose.
	if coreProgressWanted; then
		# shellcheck disable=SC2046
		coreMksquashfs "$1" "$part" -noappend $(store_squashfs_quietOpt) \
			-comp "${STST_SQUASHFS_COMP:-$ststDef_squashfs_comp}" \
			$(coreListWords "$(coreOptValue squashfs.opts)") || return 1
		# The progress bar ends without a newline.
		echo
	else
		# shellcheck disable=SC2046
		coreMksquashfs "$1" "$part" -noappend -no-progress \
			-comp "${STST_SQUASHFS_COMP:-$ststDef_squashfs_comp}" \
			$(coreListWords "$(coreOptValue squashfs.opts)") >/dev/null ||
			return 1
	fi
	faultPoint genBuild
	chmod a-x "$part"
}

# store_squashfs_genSeal <gen>
#
# sync, superblock check, rename to the final name, sync.
#
# The superblock check (unsquashfs -s) is the only content check so far;
# only its return code counts. A deeper check, e.g. reading all data, is
# a candidate for a validation plugin (see coreValidate).
store_squashfs_genSeal() {
	local part final
	part=$stackStore/gen/$1.sqfs.part
	final=$stackStore/gen/$1.sqfs
	[ -f "$part" ] || {
		eerror "$part does not exist"
		return 1
	}
	[ -e "$final" ] && {
		eerror "$final already exists"
		return 1
	}
	sync
	faultPoint genSync
	unsquashfs -s "$part" >/dev/null 2>&1 || {
		eerror "$part is not a valid squashfs image"
		return 1
	}
	mv -f "$part" "$final" || return 1
	faultPoint genRename
	sync
}

# store_squashfs_genRemove <gen>
store_squashfs_genRemove() {
	rm -f "$stackStore/gen/$1.sqfs" || return 1
	sync
}

# store_squashfs_genRemovePart <gen>
store_squashfs_genRemovePart() {
	rm -f "$stackStore/gen/$1.sqfs.part" || return 1
	sync
}

# store_squashfs_genMount <gen> <target> [<options>]
#
# Mounts the generation read-only via a loop device.
store_squashfs_genMount() {
	mount -t squashfs -o "ro,loop${3:+,$3}" \
		"$stackStore/gen/$1.sqfs" "$2"
}
