# shellcheck shell=sh
#
# stst – Zeiger-Plugin "symlink"
#
# Zeiger sind relative Symlinks im Store, z. B. current -> gen/00043.sqfs.
# Umgesetzt wird ausschließlich per rename: neuer Symlink unter einem
# temporären Namen, dann "mv -T" auf den Zeigernamen, dann sync. Den
# relativen Pfad einer Generation liefert das Store-Plugin (genRel).
#
# SPDX-License-Identifier: GPL-2.0-only

ptr_symlink_caps() {
	echo symlink
}

# ptr_symlink_get <store> <name>
#
# Gibt die Generationskennung aus, auf die der Zeiger verweist. Ob die
# Generation existiert, prüft der Kern. Exit-Code 1, wenn der Zeiger
# fehlt oder kein Symlink ist.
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
	mv -f -T "$tmp" "$1/$2" || return 1
	sync
}

# ptr_symlink_del <store> <name>
ptr_symlink_del() {
	rm -f "$1/$2" || return 1
	sync
}

# ptr_symlink_clean <store>
#
# Entfernt temporäre Symlinks abgebrochener Umsetzungen.
ptr_symlink_clean() {
	local f
	for f in "$1"/.*.tmp; do
		[ -L "$f" ] || continue
		rm -f "$f" || return 1
	done
	return 0
}
