# shellcheck shell=sh
# Variablen wie STST_KEEP, storePlugin und ptrPlugin wertet der Kern aus.
# shellcheck disable=SC2034
#
# Commit-Transaktion, Validierung und gc im Kern, mit Store "squashfs" und
# Zeiger "symlink". Die gemergte Sicht ist hier ein gewöhnliches
# Verzeichnis; root ist nicht nötig.
#
# Absturzmatrix: Für jeden Fehlerinjektionspunkt des Commits wird geprüft,
# dass danach current auf eine versiegelte Generation mit dem erwarteten
# Inhalt zeigt, dass gc aufräumt und dass der nächste Commit gelingt
# (doc/design.rst, Abschnitt "Absturzanalyse").
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs
testLoadCore


storePlugin=squashfs
ptrPlugin=symlink
commitView=$(testTmpDir)

# commitFresh: leerer Store unter neuem Pfad.
commitFresh() {
	stackStore=$(testTmpDir)/store
	mkdir -p "$stackStore"
}

# commitWith <inhalt> [<kommando>...]: Sicht füllen, dann committen.
commitWith() {
	echo "$1" >"$commitView/datei"
	shift
	"$@" coreCommit "$commitView" >/dev/null 2>&1
}

# commitTmpCount: Anzahl temporärer Zeiger-Symlinks im Store.
commitTmpCount() {
	commitN=0
	for commitF in "$stackStore"/.*.tmp; do
		[ -L "$commitF" ] && commitN=$((commitN + 1))
	done
	echo "$commitN"
}

# commitState: Generationen, Arbeitsnamen und Zeiger in einer Zeile.
commitState() {
	printf 'gen=%s part=%s cur=%s prev=%s valid=%s tmp=%s' \
		"$(storeCall genList | tr '\n' ' ')" \
		"$(storeCall genParts | tr '\n' ' ')" \
		"$(corePtrGet current)" \
		"$(corePtrGet previous)" \
		"$(corePtrGet valid)" \
		"$(commitTmpCount)"
}

# --- Normalbetrieb mit Defaults (keep=1, validate=build, gc=auto) -----

commitFresh
assertStatus 0 "erster Commit" commitWith A
assertEq "gen=00001  part= cur=00001 prev= valid=00001 tmp=0" \
	"$(commitState)" "nach erstem Commit"
assertEq A "$(testGenCat 00001 datei)" "Inhalt Generation 1"

assertStatus 0 "zweiter Commit" commitWith B
assertEq "gen=00002  part= cur=00002 prev= valid=00002 tmp=0" \
	"$(commitState)" "keep=1 verwirft die vorige Generation"
assertEq B "$(testGenCat 00002 datei)" "Inhalt Generation 2"

# --- keep=2 hält previous ---------------------------------------------

commitFresh
STST_KEEP=2
commitWith A
commitWith B
commitWith C
assertEq "gen=00002 00003  part= cur=00003 prev=00002 valid=00003 tmp=0" \
	"$(commitState)" "keep=2"
unset STST_KEEP

# --- validate=manual: valid und seine Generation bleiben ---------------

commitFresh
commitWith A
STST_VALIDATE=manual
commitWith B
assertEq "gen=00001 00002  part= cur=00002 prev=00001 valid=00001 tmp=0" \
	"$(commitState)" "validate=manual hält die validierte Generation"
coreValidate >/dev/null 2>&1
assertEq "gen=00002  part= cur=00002 prev= valid=00002 tmp=0" \
	"$(commitState)" "coreValidate gibt die alte Generation frei"
unset STST_VALIDATE

# --- gc=manual: nichts wird automatisch entfernt -----------------------

commitFresh
STST_GC=manual
commitWith A
commitWith B
assertEq "gen=00001 00002  part= cur=00002 prev=00001 valid=00002 tmp=0" \
	"$(commitState)" "gc=manual"
coreGc >/dev/null 2>&1
assertEq "gen=00002  part= cur=00002 prev= valid=00002 tmp=0" \
	"$(commitState)" "manuelles gc"
unset STST_GC

# --- gc ohne auflösbares current entfernt nur Arbeitsnamen ------------

commitFresh
commitWith A
rm -f "$stackStore/current"
: >"$stackStore/gen/00005.sqfs.part"
coreGc >/dev/null 2>&1
assertEq "gen=00001  part= cur= prev= valid=00001 tmp=0" \
	"$(commitState)" "gc ohne current"

# --- Fehlerhafter Bau lässt den Zustand unverändert --------------------

commitFresh
commitWith A
assertStatus 1 "Commit ohne Sicht" coreCommit "$commitView/gibtsnicht"
assertEq "gen=00001  part= cur=00001 prev= valid=00001 tmp=0" \
	"$(commitState)" "nach fehlgeschlagenem Bau"

# --- Absturzmatrix -----------------------------------------------------
#
# <schritt>:<erwarteter Inhalt von current nach dem Abbruch>

for commitCase in \
	genBuild:A commitBuilt:A genSync:A genRename:A commitSealed:A \
	ptrLink.previous:A commitPrevious:A ptrLink.current:A \
	commitCurrent:B ptrLink.valid:B commitValid:B; do
	commitStep=${commitCase%%:*}
	commitExpect=${commitCase#*:}

	commitFresh
	commitWith A
	assertStatus 99 "$commitStep: Abbruch" \
		commitWith B testWithFault "$commitStep"

	commitCur=$(corePtrGet current) ||
		testFail "$commitStep: current nicht auflösbar"
	assertEq "$commitExpect" "$(testGenCat "$commitCur" datei)" \
		"$commitStep: Inhalt von current"
	corePtrGet valid >/dev/null ||
		testFail "$commitStep: valid nicht auflösbar"

	# Aufräumen und nächster Commit führen in den Normalzustand.
	assertStatus 0 "$commitStep: gc" coreGc
	assertStatus 0 "$commitStep: nächster Commit" commitWith C
	commitCur=$(corePtrGet current)
	assertEq C "$(testGenCat "$commitCur" datei)" \
		"$commitStep: Inhalt nach erneutem Commit"
	assertEq "gen=$commitCur  part= cur=$commitCur prev= valid=$commitCur tmp=0" \
		"$(commitState)" "$commitStep: Endzustand"
done

testDone
