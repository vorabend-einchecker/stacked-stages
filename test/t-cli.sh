# shellcheck shell=sh
# The exports in $(...) are meant to stay local to the subshell.
# shellcheck disable=SC2030,SC2031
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
assertStatus 1 "command without stack" runStst info

# Help after a command.
assertStatus 0 "help after a command" runStst init --help
case $(runStst init --help 2>&1) in
Usage:*) ;;
*) testFail "init --help does not print the usage" ;;
esac

# OpenRC function library: it references unset variables (like the real
# one with ZSH_VERSION) and must work; a library that cannot be loaded
# falls back to plain messages.
cliLibDir=$(testTmpDir)
cat >"$cliLibDir/functions.sh" <<'EOT'
if [ -n "$ZSH_VERSION" ]; then
	emulate sh
fi
ebegin() { printf 'FAKE %s\n' "$*"; }
eend() { return "${1:-0}"; }
einfo() { printf 'FAKE %s\n' "$*"; }
ewarn() { printf 'FAKE %s\n' "$*" >&2; }
eerror() { printf 'FAKE %s\n' "$*" >&2; }
eindent() { :; }
eoutdent() { :; }
EOT
printf 'exit 3\n' >"$cliLibDir/broken.sh"

cliMsg=$(
	export STST_FUNCTIONS="$cliLibDir/functions.sh" STST_FSTAB=/dev/null
	export STST_CONFDIR="$cliLibDir"
	runStst info doesnotexist 2>&1
)
case $cliMsg in
*'not set'* | *'unbound'*) testFail "unset variable in the function library: $cliMsg" ;;
*'FAKE Unknown stack doesnotexist'*) ;;
*) testFail "function library not used: $cliMsg" ;;
esac

cliMsg=$(
	export STST_FUNCTIONS="$cliLibDir/broken.sh" STST_FSTAB=/dev/null
	export STST_CONFDIR="$cliLibDir"
	runStst info doesnotexist 2>&1
)
case $cliMsg in
*"cannot use $cliLibDir/broken.sh"*'Unknown stack doesnotexist'*) ;;
*) testFail "broken function library not handled: $cliMsg" ;;
esac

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
