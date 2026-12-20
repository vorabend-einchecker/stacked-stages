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

# The store is exported as absolute path; all options are exported with
# their effective value except progress, lower and upper.path, which are
# exported only if set. Keyed lists are merged with their defaults.
assertEq "/var/lib/stst/ks /usr/src stst name=ks,store=squashfs,upper=tmpfs,upper.opts=size=2g|mode=0700,mode=stacked,commit=shutdown,commit.fs=one,keep=1,gc=auto,validate=build,onerror=ro,busy=proc,hookdir=/etc/stst/hooks,ptr=symlink,squashfs.comp=xz,squashfs.opts=-b|1M,delta.format=squashfs,fold.checksum=auto,fsck=auto,ovl.opts=redirect_dir=off|metacopy=off|index=off,signal.owner=root,noauto 0 0" \
	"$(runStst export-as fstab -o "$exOpts" %stst/ks /usr/src 2>&1)" "export-as fstab"

# Fixed point: an exported fstab line, read back, exports the same line.
runStst export-as fstab -o "$exOpts" %stst/ks /usr/src >"$exDir/fstab"
exOut=$(export STST_FSTAB="$exDir/fstab" STST_CONFDIR="$exDir/none"
	runStst export-as fstab ks 2>&1)
assertEq "$(cat "$exDir/fstab")" "$exOut" "fstab export is a fixed point"

# Fixed point for conf.d; the store is written as absolute path.
mkdir -p "$exDir/conf.d"
runStst export-as confd -o "$exOpts" %stst/ks /usr/src >"$exDir/conf.d/stst.ks"
grep -qx "STST_SOURCE='/var/lib/stst/ks'" "$exDir/conf.d/stst.ks" ||
	testFail "store not exported as absolute path: $(cat "$exDir/conf.d/stst.ks")"
grep -qx "STST_KEEP='1'" "$exDir/conf.d/stst.ks" ||
	testFail "persistent default keep not exported"
grep -q "STST_PROGRESS" "$exDir/conf.d/stst.ks" &&
	testFail "volatile default progress exported"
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

# Merge key by key: the value of the admin wins, other defaults stay.
case $(runStst export-as fstab -o 'name=m,store=squashfs,ovl.opts=index=on|xino=off' /s /m 2>&1) in
*'ovl.opts=redirect_dir=off|metacopy=off|index=on|xino=off,'*) ;;
*) testFail "ovl.opts not merged with its defaults" ;;
esac
case $(runStst export-as fstab -o 'name=m,store=squashfs,upper.opts=size=1g' /s /m 2>&1) in
*'upper.opts=mode=0755|size=1g,'*) ;;
*) testFail "upper.opts not merged with its defaults" ;;
esac

# An empty squashfs.opts is a decision and is exported as such; it stays
# a fixed point through fstab and conf.d.
exOut=$(runStst export-as fstab -o 'name=e,store=squashfs,squashfs.opts=' /s /e 2>&1)
case $exOut in
*',squashfs.opts=,'*) ;;
*) testFail "empty squashfs.opts not exported: $exOut" ;;
esac
runStst export-as confd -o 'name=e,store=squashfs,squashfs.opts=' /s /e >"$exDir/conf.d/stst.e"
grep -qx "STST_SQUASHFS_OPTS=''" "$exDir/conf.d/stst.e" ||
	testFail "empty squashfs.opts not in conf.d export"
exOut=$(export STST_FSTAB=/dev/null STST_CONFDIR="$exDir/conf.d" STST_RCCONF=/dev/null
	runStst export-as confd e 2>&1)
assertEq "$(cat "$exDir/conf.d/stst.e")" "$exOut" "conf.d export with empty list is a fixed point"

# Options exported only if set.
case $(runStst export-as fstab -o 'name=p,store=squashfs' /s /p 2>&1) in
*progress=* | *lower=* | *upper.path=*) testFail "ifset option exported without being set" ;;
esac
case $(runStst export-as fstab -o 'name=p,store=squashfs,progress=off' /s /p 2>&1) in
*progress=off*) ;;
*) testFail "progress not exported when set" ;;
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
