# shellcheck shell=sh
#
# Multicall frontend sbin/stst: version, help, error cases and behaviour
# by program name.
#
# SPDX-License-Identifier: GPL-2.0-only

ststBin=$TEST_TOPDIR/sbin/stst

# Run the frontend with the test shell, not via its shebang.
runStst() {
	# shellcheck disable=SC2086
	$STST_SHELL "$ststBin" "$@"
}

cliVersion=$(runStst version 2>&1)
case $cliVersion in
'stst '*) ;;
*) testFail "version: unexpected output '$cliVersion'" ;;
esac

assertStatus 0 "help" runStst help
assertStatus 0 "no arguments" runStst
assertStatus 1 "unknown command" runStst doesnotexist
assertStatus 1 "planned command" runStst checkpoint
assertStatus 1 "command without stack" runStst status

# Program names via symlinks to the same script.
cliDir=$(testTmpDir)
mkdir -p "$cliDir/sbin"
ln -s "$TEST_TOPDIR/lib" "$cliDir/lib"
for cliName in stst mount.stst umount.stst stst-init otherName; do
	ln -s "$ststBin" "$cliDir/sbin/$cliName"
done

runAs() {
	cliAs=$1
	shift
	# shellcheck disable=SC2086
	$STST_SHELL -c '. "$0"' "$cliDir/sbin/$cliAs" "$@"
}

assertStatus 0 "called as stst" runAs stst version
assertStatus 1 "called as mount.stst" runAs mount.stst
assertStatus 1 "called as umount.stst" runAs umount.stst
assertStatus 1 "called as stst-init" runAs stst-init
assertStatus 1 "unknown program name" runAs otherName

cliMsg=$(runAs mount.stst 2>&1)
case $cliMsg in
'mount.stst: '*) ;;
*) testFail "message does not carry the program name: '$cliMsg'" ;;
esac

testDone
