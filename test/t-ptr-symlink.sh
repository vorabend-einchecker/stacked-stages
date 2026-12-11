# shellcheck shell=sh
#
# lib/stst/ptr/symlink.sh: Setzen, Lesen, Entfernen, abgebrochene
# Umsetzung.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore

# shellcheck disable=SC2034 # vom Kern ausgewertet
storePlugin=squashfs
# shellcheck disable=SC2034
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

ptrCall del "$ptrStore" current
[ -L "$ptrStore/current" ] && testFail "del entfernt den Zeiger nicht"
assertStatus 0 "del ohne Zeiger" ptrCall del "$ptrStore" current

testDone
