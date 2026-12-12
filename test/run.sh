#!/bin/sh
#
# Test runner. Runs all test/t-*.sh one after another with the shell from
# STST_SHELL (default: sh), e.g.
#
#   STST_SHELL=dash sh test/run.sh
#   STST_SHELL="busybox ash" sh test/run.sh
#
# Single tests: sh test/run.sh test/t-cli.sh
#
# A test that ends with exit code 77 counts as skipped (e.g. a missing
# tool), not as a failure.
#
# SPDX-License-Identifier: GPL-2.0-only

set -u

case $0 in
*/*) testDir=${0%/*} ;;
*) testDir=. ;;
esac
TEST_TOPDIR=$(cd "$testDir/.." && pwd) || exit 1
export TEST_TOPDIR

STST_SHELL=${STST_SHELL:-sh}
export STST_SHELL

if [ $# -eq 0 ]; then
	set -- "$TEST_TOPDIR"/test/t-*.sh
fi

# runUnmountBelow <path>
#
# Unmounts everything below <path>, newest first, so that "rm -rf" does
# not reach into mounted file systems.
runUnmountBelow() {
	runTries=0
	while [ $runTries -lt 50 ]; do
		runLast=
		while read -r _ _ _ _ runMp _; do
			case $runMp in
			"$1"/*) runLast=$runMp ;;
			esac
		done </proc/self/mountinfo
		[ -n "$runLast" ] || return 0
		umount "$runLast" 2>/dev/null || umount -l "$runLast" || return 1
		runTries=$((runTries + 1))
	done
	return 1
}

runTotal=0
runFailed=0
runSkipped=0

printf 'Shell: %s\n' "$STST_SHELL"

for runTest in "$@"; do
	runTotal=$((runTotal + 1))
	TEST_TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/stst-test.XXXXXX") || exit 1
	export TEST_TMPROOT
	# STST_SHELL may consist of several words ("busybox ash").
	# shellcheck disable=SC2086
	TEST_FILE=$runTest $STST_SHELL -c \
		'. "$TEST_TOPDIR/test/lib.sh"; . "$TEST_FILE"'
	runRc=$?
	case $runRc in
	0) printf 'ok    %s\n' "${runTest##*/}" ;;
	77)
		printf 'skip  %s\n' "${runTest##*/}"
		runSkipped=$((runSkipped + 1))
		;;
	*)
		printf 'FAIL  %s\n' "${runTest##*/}"
		runFailed=$((runFailed + 1))
		;;
	esac
	if ! runUnmountBelow "$TEST_TMPROOT"; then
		printf 'FAIL  %s: mounts below %s remain\n' \
			"${runTest##*/}" "$TEST_TMPROOT"
		runFailed=$((runFailed + 1))
		continue
	fi
	rm -rf "$TEST_TMPROOT"
done

printf '%d tests, %d failed, %d skipped\n' \
	"$runTotal" "$runFailed" "$runSkipped"
[ "$runFailed" -eq 0 ]
