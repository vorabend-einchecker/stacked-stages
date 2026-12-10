# shellcheck shell=sh
#
# Hilfsfunktionen für die Tests. Wird von test/run.sh vor jedem Test
# eingebunden.
#
# SPDX-License-Identifier: GPL-2.0-only

testFailures=0

testFail() {
	printf '  FEHLER: %s\n' "$*" >&2
	testFailures=$((testFailures + 1))
}

# assertEq <erwartet> <ist> <beschreibung>
assertEq() {
	if [ "$1" != "$2" ]; then
		testFail "$3: erwartet '$1', erhalten '$2'"
	fi
}

# assertStatus <erwartet> <beschreibung> <kommando> [<argumente>...]
#
# Führt das Kommando in einer Subshell aus und vergleicht den Exit-Code.
# Ausgaben werden verworfen.
assertStatus() {
	assertExpected=$1
	assertWhat=$2
	shift 2
	("$@") >/dev/null 2>&1
	assertActual=$?
	assertEq "$assertExpected" "$assertActual" "$assertWhat (Exit-Code)"
}

# testTmpDir
#
# Legt ein temporäres Verzeichnis an und gibt den Pfad aus. run.sh räumt
# TEST_TMPROOT nach jedem Test ab.
testTmpDir() {
	mktemp -d "$TEST_TMPROOT/t.XXXXXX"
}

testDone() {
	[ "$testFailures" -eq 0 ]
	exit $?
}
