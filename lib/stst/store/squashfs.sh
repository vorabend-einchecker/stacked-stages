# shellcheck shell=sh
# stackStore setzt der Kern.
# shellcheck disable=SC2154
#
# stst – Store-Plugin "squashfs"
#
# Generationen sind SquashFS-Images unter <store>/gen/NNNNN.sqfs, im Bau
# unter dem Arbeitsnamen NNNNN.sqfs.part. Der Store-Pfad steht in
# stackStore.
#
# Konfiguration:
#   STST_SQUASHFS_COMP   Kompressor für mksquashfs (Default: xz)
#   STST_SQUASHFS_OPTS   weitere Optionen für mksquashfs, durch Leerzeichen
#                        getrennt (nur über conf.d)
#
# SPDX-License-Identifier: GPL-2.0-only

store_squashfs_caps() {
	echo image
}

# store_squashfs_genRel <gen>: Pfad der Generation relativ zum Store.
store_squashfs_genRel() {
	printf 'gen/%s.sqfs\n' "$1"
}

# store_squashfs_genFile <gen>: absoluter Pfad der Generation.
store_squashfs_genFile() {
	printf '%s/gen/%s.sqfs\n' "$stackStore" "$1"
}

# store_squashfs_genList: versiegelte Generationen, aufsteigend.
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

# store_squashfs_genParts: unversiegelte Generationen (Arbeitsnamen).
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

# store_squashfs_genBuild <sicht> <gen>
#
# Baut das Image unter dem Arbeitsnamen. Die Statistik von mksquashfs
# (stdout) wird verworfen, Fehlermeldungen (stderr) bleiben sichtbar.
store_squashfs_genBuild() {
	local part
	part=$stackStore/gen/$2.sqfs.part
	[ -d "$1" ] || {
		eerror "View $1 is not a directory"
		return 1
	}
	mkdir -p "$stackStore/gen" || return 1
	rm -f "$part" || return 1
	# STST_SQUASHFS_OPTS wird absichtlich in Wörter zerlegt.
	# shellcheck disable=SC2086
	mksquashfs "$1" "$part" -noappend -no-progress \
		-comp "${STST_SQUASHFS_COMP:-xz}" ${STST_SQUASHFS_OPTS:-} >/dev/null ||
		return 1
	faultPoint genBuild
	chmod a-x "$part"
}

# store_squashfs_genSeal <gen>
#
# sync, Prüfung des Superblocks, rename auf den endgültigen Namen, sync.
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

# store_squashfs_genMount <gen> <ziel> [<optionen>]
#
# Mountet die Generation read-only per Loop-Device.
store_squashfs_genMount() {
	mount -t squashfs -o "ro,loop${3:+,$3}" \
		"$stackStore/gen/$1.sqfs" "$2"
}
