# shellcheck shell=sh
#
# Multicall-Frontend sbin/stst: Versionsausgabe, Hilfe, Fehlerfälle und
# Verhalten nach Aufrufnamen.
#
# SPDX-License-Identifier: GPL-2.0-only

ststBin=$TEST_TOPDIR/sbin/stst

# Das Frontend selbst mit der Test-Shell ausführen, nicht per Shebang.
runStst() {
	# shellcheck disable=SC2086
	$STST_SHELL "$ststBin" "$@"
}

cliVersion=$(runStst version 2>&1)
case $cliVersion in
'stst '*) ;;
*) testFail "version: unerwartete Ausgabe '$cliVersion'" ;;
esac

assertStatus 0 "help" runStst help
assertStatus 0 "ohne Argumente" runStst
assertStatus 1 "unbekanntes Kommando" runStst gibtsnicht
assertStatus 1 "geplantes Kommando" runStst checkpoint
assertStatus 1 "Kommando ohne Stapel" runStst status

# Aufrufnamen über Symlinks auf dasselbe Script.
cliDir=$(testTmpDir)
mkdir -p "$cliDir/sbin"
ln -s "$TEST_TOPDIR/lib" "$cliDir/lib"
for cliName in stst mount.stst umount.stst stst-init andererName; do
	ln -s "$ststBin" "$cliDir/sbin/$cliName"
done

runAs() {
	cliAs=$1
	shift
	# shellcheck disable=SC2086
	$STST_SHELL -c '. "$0"' "$cliDir/sbin/$cliAs" "$@"
}

assertStatus 0 "Aufruf als stst" runAs stst version
assertStatus 1 "Aufruf als mount.stst" runAs mount.stst
assertStatus 1 "Aufruf als umount.stst" runAs umount.stst
assertStatus 1 "Aufruf als stst-init" runAs stst-init
assertStatus 1 "unbekannter Aufrufname" runAs andererName

cliMsg=$(runAs mount.stst 2>&1)
case $cliMsg in
'mount.stst: '*) ;;
*) testFail "Meldung trägt nicht den Aufrufnamen: '$cliMsg'" ;;
esac

testDone
