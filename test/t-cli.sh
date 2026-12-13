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

# --- export-as (options in canonical order) ----------------------------

exDir=$(testTmpDir)
exOpts='name=ks,store=squashfs,upper.opts=size=2g|mode=0700,commit=shutdown,squashfs.opts=-b|1M'

assertEq "%stst/ks /usr/src stst $exOpts,noauto 0 0" \
	"$(runStst export-as fstab -o "$exOpts" %stst/ks /usr/src 2>&1)" "export-as fstab"

# Fixed point: an exported fstab line, read back, exports the same line.
runStst export-as fstab -o "$exOpts" %stst/ks /usr/src >"$exDir/fstab"
exOut=$(export STST_FSTAB="$exDir/fstab" STST_CONFDIR="$exDir/none"
	runStst export-as fstab ks 2>&1)
assertEq "$(cat "$exDir/fstab")" "$exOut" "fstab export is a fixed point"

# Fixed point for conf.d; STST_SOURCE is left out for %stst/<name>.
mkdir -p "$exDir/conf.d"
runStst export-as confd -o "$exOpts" %stst/ks /usr/src >"$exDir/conf.d/stst.ks"
case $(cat "$exDir/conf.d/stst.ks") in
*STST_SOURCE*) testFail "STST_SOURCE exported for the default source" ;;
esac
grep -qx "STST_UPPER_OPTS='size=2g|mode=0700'" "$exDir/conf.d/stst.ks" ||
	testFail "list value not quoted: $(cat "$exDir/conf.d/stst.ks")"
exOut=$(export STST_FSTAB=/dev/null STST_CONFDIR="$exDir/conf.d" STST_RCCONF=/dev/null
	runStst export-as confd ks 2>&1)
assertEq "$(cat "$exDir/conf.d/stst.ks")" "$exOut" "confd export is a fixed point"

# Another source is exported.
case $(runStst export-as confd -o "$exOpts" /srv/ks /usr/src 2>&1) in
*"STST_SOURCE='/srv/ks'"*) ;;
*) testFail "absolute source not exported to conf.d" ;;
esac

assertStatus 1 "export-as without format" runStst export-as
assertStatus 1 "export-as with unknown format" runStst export-as xml ks
assertStatus 1 "export-as kernel-cmdline (root stage)" runStst export-as kernel-cmdline ks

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
