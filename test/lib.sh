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

# testRequire <kommando>...
#
# Überspringt den Test (Exit-Code 77), wenn ein Kommando fehlt.
testRequire() {
	for testCmd in "$@"; do
		if ! command -v "$testCmd" >/dev/null 2>&1; then
			printf '  übersprungen: %s fehlt\n' "$testCmd" >&2
			exit 77
		fi
	done
}

# testRequireRoot
#
# Überspringt den Test, wenn nicht als root oder ohne Mount-Rechte
# (z. B. in einem nicht privilegierten Container) ausgeführt.
testRequireRoot() {
	if [ "$(id -u)" -ne 0 ]; then
		printf '  übersprungen: braucht root\n' >&2
		exit 77
	fi
	testRootProbe=$(testTmpDir)
	if ! mount -t tmpfs none "$testRootProbe" 2>/dev/null; then
		printf '  übersprungen: keine Mount-Rechte\n' >&2
		exit 77
	fi
	umount "$testRootProbe"
}

# testLoadCore
#
# Bindet lib/stst/core.sh mit der schlichten Ersatzausgabe ein.
testLoadCore() {
	STST_LIBDIR=$TEST_TOPDIR/lib/stst
	STST_FUNCTIONS=none
	# shellcheck source=../lib/stst/core.sh
	. "$STST_LIBDIR/core.sh"
	# shellcheck source=../lib/stst/stack.sh
	. "$STST_LIBDIR/stack.sh"
	# shellcheck source=../lib/stst/config.sh
	. "$STST_LIBDIR/config.sh"
	coreMsgInit
}

# testWithFault <schritt> <kommando> [<argumente>...]
#
# Führt das Kommando mit STST_FAULT=<schritt> aus. Zusammen mit
# assertStatus läuft das in einer Subshell; faultPoint beendet dann nur
# diese mit Exit-Code 99.
testWithFault() {
	STST_FAULT=$1
	shift
	"$@"
}

# testGenCat <gen> <datei>
#
# Gibt eine Datei aus der SquashFS-Generation <gen> in stackStore aus.
testGenCat() {
	testCatDir=$(testTmpDir)
	rmdir "$testCatDir"
	unsquashfs -d "$testCatDir" "$stackStore/gen/$1.sqfs" >/dev/null 2>&1 ||
		return 1
	cat "$testCatDir/$2"
	rm -rf "$testCatDir"
}

testDone() {
	[ "$testFailures" -eq 0 ]
	exit $?
}
