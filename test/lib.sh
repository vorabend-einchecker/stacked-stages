# shellcheck shell=sh
#
# Helper functions for the tests. Sourced by test/run.sh before every
# test.
#
# SPDX-License-Identifier: GPL-2.0-only

testFailures=0

testFail() {
	printf '  ERROR: %s\n' "$*" >&2
	testFailures=$((testFailures + 1))
}

# assertEq <expected> <actual> <description>
assertEq() {
	if [ "$1" != "$2" ]; then
		testFail "$3: expected '$1', got '$2'"
	fi
}

# assertStatus <expected> <description> <command> [<arguments>...]
#
# Runs the command in a subshell and compares the exit code. Output is
# discarded.
assertStatus() {
	assertExpected=$1
	assertWhat=$2
	shift 2
	("$@") >/dev/null 2>&1
	assertActual=$?
	assertEq "$assertExpected" "$assertActual" "$assertWhat (exit code)"
}

# testTmpDir
#
# Creates a temporary directory and prints its path. run.sh removes
# TEST_TMPROOT after every test.
testTmpDir() {
	mktemp -d "$TEST_TMPROOT/t.XXXXXX"
}

# testRequire <command>...
#
# Skips the test (exit code 77) if a command is missing.
testRequire() {
	for testCmd in "$@"; do
		if ! command -v "$testCmd" >/dev/null 2>&1; then
			printf '  skipped: %s is missing\n' "$testCmd" >&2
			exit 77
		fi
	done
}

# testRequireRoot
#
# Skips the test if not run as root or without permission to mount
# (e.g. in an unprivileged container).
testRequireRoot() {
	if [ "$(id -u)" -ne 0 ]; then
		printf '  skipped: needs root\n' >&2
		exit 77
	fi
	testRootProbe=$(testTmpDir)
	if ! mount -t tmpfs none "$testRootProbe" 2>/dev/null; then
		printf '  skipped: no permission to mount\n' >&2
		exit 77
	fi
	umount "$testRootProbe"
}

# testLoadCore
#
# Sources the library with the plain fallback output.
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

# testWithFault <step> <command> [<arguments>...]
#
# Runs the command with STST_FAULT=<step>. Together with assertStatus it
# runs in a subshell; faultPoint then terminates only that subshell, with
# exit code 99.
testWithFault() {
	STST_FAULT=$1
	shift
	"$@"
}

# testGenCat <gen> <file>
#
# Prints a file from the SquashFS generation <gen> in stackStore.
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
