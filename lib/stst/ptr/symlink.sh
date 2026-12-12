# shellcheck shell=sh
#
# stst – Zeiger-Plugin "symlink"
#
# Zeiger sind relative Symlinks im Store, z. B. current -> gen/00043.sqfs.
# Umgesetzt wird ausschließlich per rename: neuer Symlink unter einem
# temporären Namen, dann mv auf den Zeigernamen, dann sync. Den relativen
# Pfad einer Generation liefert das Store-Plugin (genRel).
#
# Zeigt der alte Zeiger auf ein Verzeichnis, würde mv den neuen Symlink
# hineinverschieben; dann ist "mv -T" nötig. busybox kennt -T erst ab
# einer neueren Version als in Alpine 3.12 (1.31). Für Image-Generationen
# (Dateien) genügt ein einfaches mv, das per rename(2) den Symlink
# selbst ersetzt.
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
# Entfernt temporäre Symlinks abgebrochener Umsetzungen.
ptr_symlink_clean() {
	local f
	for f in "$1"/.*.tmp; do
		[ -L "$f" ] || continue
		rm -f "$f" || return 1
	done
	return 0
}
