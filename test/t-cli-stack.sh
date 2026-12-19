# shellcheck shell=sh
#
# Stacks managed by mount, with a real stack: fstab line, mount.stst and umount.stst,
# command stst (list, init [--clear], info, commit, discard, validate,
# gc), runtime record. Needs root.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs fuser
testRequireRoot

clBase=$(testTmpDir)
STST_CONFDIR=$clBase/conf.d
STST_FSTAB=$clBase/fstab
STST_RCCONF=$clBase/rc.conf
STST_FUNCTIONS=none
STST_RUN=$clBase/run
export STST_CONFDIR STST_FSTAB STST_RCCONF STST_FUNCTIONS STST_RUN
mkdir -p "$STST_CONFDIR" "$clBase/target"
clOpts="name=src,store=squashfs,squashfs.opts=-force-uid|root|-force-gid|root"
printf '%s %s stst %s,noauto 0 0\n' "$clBase/store" "$clBase/target" "$clOpts" >"$STST_FSTAB"

# clAs <program name> <arguments>...: run the multicall script under
# another name, like a symlink would.
clDir=$(testTmpDir)
mkdir -p "$clDir/sbin"
ln -s "$TEST_TOPDIR/lib" "$clDir/lib"
for clName in stst mount.stst umount.stst; do
	ln -s "$TEST_TOPDIR/sbin/stst" "$clDir/sbin/$clName"
done
clAs() {
	clProg=$1
	shift
	# shellcheck disable=SC2086
	$STST_SHELL -c '. "$0"' "$clDir/sbin/$clProg" "$@"
}

clRun() {
	clAs stst "$@"
}

# clInfo <field> [<stack>]
clInfo() {
	clRun info "${2:-src}" 2>/dev/null | sed -n "s/^$1 *//p"
}

assertEq src "$(clRun list)" "list"

echo A >"$clBase/target/file"
assertStatus 0 "init from fstab" clRun init src
assertEq 00001 "$(clInfo current)" "current after init"
assertEq A "$(cat "$clBase/target/file")" "init keeps the tree"
assertStatus 1 "second init" clRun init src
assertEq mount "$(clInfo managed-by)" "managed by mount before mount"
assertEq fstab "$(clInfo defined-by)" "defined by fstab"

assertStatus 0 "mount.stst" clAs mount.stst "$clBase/store" "$clBase/target" -o "rw,$clOpts,noauto"
assertEq "generation 00001 with upper tmpfs" "$(clInfo mounted)" "info mounted"
assertEq fstab "$(clInfo defined-by)" "defined-by from record"
assertEq no "$(clInfo changes)" "no changes"
assertEq "generation 00001 with upper tmpfs" "$(clInfo mounted "$clBase/target")" "info by mount point"
assertStatus 0 "repeated mount.stst" clAs mount.stst "$clBase/store" "$clBase/target" -o "$clOpts"
assertStatus 1 "init of a mounted stack" clRun init src

# The record wins over a changed configuration.
sed -i 's/,noauto/,keep=3,noauto/' "$STST_FSTAB"
case $(clInfo options) in
*keep=3*) testFail "info uses the changed fstab instead of the record" ;;
esac

echo B >"$clBase/target/file"
assertEq yes "$(clInfo changes)" "changes"
assertStatus 0 "commit" clRun commit src
assertEq 00002 "$(clInfo current)" "current after commit"
assertEq B "$(cat "$clBase/target/file")" "content after commit"
assertStatus 0 "commit --force" clRun commit src --force
assertEq 00003 "$(clInfo current)" "commit --force"
assertStatus 1 "unknown option" clRun commit src --doesnotexist
for clFlag in --one-fs --one-filesystem --cross-fs --cross-filesystem; do
	mkdir -p "$clBase/target/sub"
	mount -t tmpfs clsub "$clBase/target/sub" && echo x >"$clBase/target/sub/x"
	assertStatus 0 "commit $clFlag" clRun commit src "$clFlag" --force
	clFound=one
	[ ! -e "$clBase/target/sub/x" ] || clFound=cross
	case $clFlag in
	*$clFound*) ;;
	*) testFail "commit $clFlag acts like $clFound" ;;
	esac
done
rm -r "$clBase/target/sub"
assertStatus 0 "commit without sub" clRun commit src
clGen=$(clInfo current)
assertStatus 1 "discard takes no file system option" clRun discard src --one-fs

echo C >"$clBase/target/file"
assertStatus 0 "discard" clRun discard src
assertEq B "$(cat "$clBase/target/file")" "discard discards"
assertEq "$clGen" "$(clInfo current)" "discard does not commit"

assertStatus 0 "validate" clRun validate src
assertStatus 0 "gc" clRun gc src
assertStatus 0 "umount.stst" clAs umount.stst "$clBase/target"
assertEq no "$(clInfo mounted)" "after umount"
[ -e "$clBase/run/src/stack" ] && testFail "runtime record left after umount"
assertStatus 32 "umount.stst without stack" clAs umount.stst "$clBase/target"
assertStatus 1 "unknown stack" clRun info doesnotexist

# A plain umount removes only the overlay; umount.stst finds the stack by
# its record and finishes the job.
assertStatus 0 "mount.stst again" clAs mount.stst "$clBase/store" "$clBase/target" -o "$clOpts"
umount "$clBase/target"
assertStatus 0 "umount.stst after a plain umount" clAs umount.stst "$clBase/target"
assertEq "" "$(grep " $clBase/target " /proc/self/mounts)" "nothing left mounted"

# A stack managed by OpenRC is not mounted by the helper.
printf 'STST_KEEP=2\n' >"$STST_CONFDIR/stst.src"
assertStatus 32 "mount.stst for a service stack" \
	clAs mount.stst "$clBase/store" "$clBase/target" -o "$clOpts"
rm -f "$STST_CONFDIR/stst.src"

# --- explicit definition, init --clear ---------------------------------

mkdir -p "$clBase/target2/sub"
echo D >"$clBase/target2/file"
echo E >"$clBase/target2/.hidden"
echo F >"$clBase/target2/sub/file"
clOpts2="name=clr,store=squashfs"

# Refused while another file system is mounted below the tree.
mount -t tmpfs none "$clBase/target2/sub"
assertStatus 1 "init --clear with a mount below" \
	clRun init -o "$clOpts2" "$clBase/store2" "$clBase/target2" --clear
umount "$clBase/target2/sub"

assertStatus 0 "init -o --clear" \
	clRun init -o "$clOpts2" "$clBase/store2" "$clBase/target2" --clear
assertEq "" "$(ls -A "$clBase/target2")" "tree is empty"
assertStatus 0 "mount.stst without fstab line" \
	clAs mount.stst "$clBase/store2" "$clBase/target2" -o "$clOpts2"
assertEq "mount options" "$(clInfo defined-by clr)" "defined by mount options"
assertEq D "$(cat "$clBase/target2/file")" "content from the generation"
assertEq E "$(cat "$clBase/target2/.hidden")" "hidden file in the generation"
assertEq F "$(cat "$clBase/target2/sub/file")" "subdirectory in the generation"
assertEq "clr src" "$(clRun list | tr '\n' ' ' | sed 's/ $//')" "list includes mounted stacks"
assertStatus 0 "umount clr" clAs umount.stst "$clBase/target2"
assertStatus 1 "unknown option for init" clRun init clr --doesnotexist

# --- %stst/ source ------------------------------------------------------

STST_STOREDIR=$clBase/storedir
export STST_STOREDIR
mkdir -p "$clBase/target3"
echo G >"$clBase/target3/file"
clOpts3="name=pct,store=squashfs"
assertStatus 0 "init with %stst/ source" \
	clRun init -o "$clOpts3" '%stst/pct' "$clBase/target3"
[ -L "$clBase/storedir/pct/current" ] || testFail "store not below STST_STOREDIR"
assertStatus 0 "mount.stst with %stst/ source" \
	clAs mount.stst '%stst/pct' "$clBase/target3" -o "$clOpts3"
assertEq "%stst/pct ($clBase/storedir/pct)" "$(clInfo source pct)" "info shows both forms"
# The record keeps the resolved path even if STST_STOREDIR changes.
STST_STOREDIR=$clBase/elsewhere
assertEq "%stst/pct ($clBase/storedir/pct)" "$(clInfo source pct)" "record wins over STST_STOREDIR"
assertStatus 0 "umount.stst pct" clAs umount.stst "$clBase/target3"

testDone
