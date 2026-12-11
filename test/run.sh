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
# Ein Test, der mit Exit-Code 77 endet, gilt als übersprungen (z. B.
# fehlendes Werkzeug); er zählt nicht als Fehler.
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

# runUnmountBelow <pfad>
#
# Hängt alle Mounts unterhalb von <pfad> aus, neueste zuerst, damit
# "rm -rf" nicht in gemountete Dateisysteme greift.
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
	# STST_SHELL darf aus mehreren Wörtern bestehen ("busybox ash").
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
		printf 'FAIL  %s: Mounts unter %s bleiben bestehen\n' \
			"${runTest##*/}" "$TEST_TMPROOT"
		runFailed=$((runFailed + 1))
		continue
	fi
	rm -rf "$TEST_TMPROOT"
done

printf '%d Tests, %d fehlgeschlagen, %d übersprungen\n' \
	"$runTotal" "$runFailed" "$runSkipped"
[ "$runFailed" -eq 0 ]
