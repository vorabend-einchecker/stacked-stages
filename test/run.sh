#!/bin/sh
#
# Testläufer. Führt alle test/t-*.sh nacheinander mit der Shell aus
# STST_SHELL aus (Default: sh), z. B.
#
#   STST_SHELL=dash sh test/run.sh
#   STST_SHELL="busybox ash" sh test/run.sh
#
# Einzelne Tests: sh test/run.sh test/t-cli.sh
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

runTotal=0
runFailed=0

printf 'Shell: %s\n' "$STST_SHELL"

for runTest in "$@"; do
	runTotal=$((runTotal + 1))
	TEST_TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/stst-test.XXXXXX") || exit 1
	export TEST_TMPROOT
	# STST_SHELL darf aus mehreren Wörtern bestehen ("busybox ash").
	# shellcheck disable=SC2086
	if TEST_FILE=$runTest $STST_SHELL -c \
		'. "$TEST_TOPDIR/test/lib.sh"; . "$TEST_FILE"'; then
		printf 'ok    %s\n' "${runTest##*/}"
	else
		printf 'FAIL  %s\n' "${runTest##*/}"
		runFailed=$((runFailed + 1))
	fi
	rm -rf "$TEST_TMPROOT"
done

printf '%d Tests, %d fehlgeschlagen\n' "$runTotal" "$runFailed"
[ "$runFailed" -eq 0 ]
