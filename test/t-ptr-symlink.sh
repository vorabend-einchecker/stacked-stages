# shellcheck shell=sh
# storePlugin und ptrPlugin wertet der Kern aus.
# shellcheck disable=SC2034
#
# lib/stst/ptr/symlink.sh: Setzen, Lesen, Entfernen, abgebrochene
# Umsetzung.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore

storePlugin=squashfs
ptrPlugin=symlink
ptrStore=$(testTmpDir)

assertStatus 1 "get ohne Zeiger" ptrCall get "$ptrStore" current

ptrCall set "$ptrStore" current 00001
assertEq gen/00001.sqfs "$(readlink "$ptrStore/current")" "relatives Ziel"
assertEq 00001 "$(ptrCall get "$ptrStore" current)" "get nach set"

ptrCall set "$ptrStore" current 00002
assertEq 00002 "$(ptrCall get "$ptrStore" current)" "get nach Umsetzen"

# Ein regulärer Eintrag ist kein Zeiger.
: >"$ptrStore/valid"
assertStatus 1 "get auf reguläre Datei" ptrCall get "$ptrStore" valid
rm -f "$ptrStore/valid"

# Abbruch zwischen ln und mv: alter Zeiger bleibt, Rest wird aufgeräumt.
assertStatus 99 "Abbruch bei ptrLink.current" \
	testWithFault ptrLink.current ptrCall set "$ptrStore" current 00003
assertEq 00002 "$(ptrCall get "$ptrStore" current)" "Zeiger nach Abbruch"
[ -L "$ptrStore/.current.tmp" ] || testFail "temporärer Symlink fehlt nach Abbruch"
ptrCall clean "$ptrStore"
[ -L "$ptrStore/.current.tmp" ] && testFail "clean entfernt temporären Symlink nicht"

# Zeiger auf Verzeichnis-Generationen (spätere writable-Stores) brauchen
# "mv -T"; ohne diese Option wird der Teil übersprungen.
store_dirstore_caps() { echo writable; }
store_dirstore_genRel() { printf 'gen/%s\n' "$1"; }
ptrMvT=$(testTmpDir)
: >"$ptrMvT/a"
if mv -T "$ptrMvT/a" "$ptrMvT/b" 2>/dev/null; then
	ptrDirStore=$(testTmpDir)
	mkdir -p "$ptrDirStore/gen/00001" "$ptrDirStore/gen/00002"
	storePlugin=dirstore
	ptrCall set "$ptrDirStore" current 00001
	ptrCall set "$ptrDirStore" current 00002
	assertEq gen/00002 "$(readlink "$ptrDirStore/current")" \
		"Umsetzen bei Verzeichnis-Ziel"
	[ -e "$ptrDirStore/gen/00001/current" ] &&
		testFail "Symlink wurde ins alte Ziel verschoben"
	storePlugin=squashfs
else
	printf '  übersprungen: mv -T nicht verfügbar\n' >&2
fi

ptrCall del "$ptrStore" current
[ -L "$ptrStore/current" ] && testFail "del entfernt den Zeiger nicht"
assertStatus 0 "del ohne Zeiger" ptrCall del "$ptrStore" current

testDone
