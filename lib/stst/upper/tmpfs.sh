# shellcheck shell=sh
# stackName und stackUpperPath setzt der Kern.
# shellcheck disable=SC2154
#
# stst – Upper-Plugin "tmpfs"
#
# Flüchtige Arbeitsschicht im RAM. stst legt unter stackUpperPath einen
# eigenen tmpfs an, darin upper/ und work/ sowie die Datei base mit der
# Generation, auf die sich der Inhalt bezieht.
#
# Konfiguration:
#   STST_UPPER_SIZE   Größe des tmpfs (Default: Kernel-Default, halbes RAM)
#
# SPDX-License-Identifier: GPL-2.0-only

upper_tmpfs_caps() {
	echo volatile
}

# upper_tmpfs_describe: Kurzbeschreibung für Meldungen.
upper_tmpfs_describe() {
	printf 'tmpfs%s at %s\n' "${STST_UPPER_SIZE:+ (${STST_UPPER_SIZE})}" \
		"$stackUpperPath"
}

# upper_tmpfs_mount <gen>
#
# Stellt upper/ und work/ bereit. Ist der tmpfs schon vorhanden (wiederholter
# Aufbau), wird er weiterverwendet, sofern er zur Generation passt.
upper_tmpfs_mount() {
	local base
	if ! coreIsMountType "$stackUpperPath" tmpfs; then
		mkdir -p "$stackUpperPath" || return 1
		mount -t tmpfs -o "mode=0755${STST_UPPER_SIZE:+,size=$STST_UPPER_SIZE}" \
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

# upper_tmpfs_dirs: upperdir und workdir, je eine Zeile.
upper_tmpfs_dirs() {
	printf '%s\n%s\n' "$stackUpperPath/upper" "$stackUpperPath/work"
}

# upper_tmpfs_isEmpty: erfolgreich, wenn keine Änderungen vorliegen.
upper_tmpfs_isEmpty() {
	local f
	for f in "$stackUpperPath"/upper/* "$stackUpperPath"/upper/.*; do
		case ${f##*/} in
		'.' | '..') continue ;;
		esac
		[ -e "$f" ] || [ -L "$f" ] || continue
		return 1
	done
	return 0
}

# upper_tmpfs_discard: tmpfs aushängen; der Inhalt ist damit verworfen.
upper_tmpfs_discard() {
	if coreIsMountType "$stackUpperPath" tmpfs; then
		umount "$stackUpperPath" || return 1
	fi
	rmdir "$stackUpperPath" 2>/dev/null
	return 0
}
