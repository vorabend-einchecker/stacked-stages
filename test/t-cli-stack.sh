# shellcheck shell=sh
#
# sbin/stst with a real stack: list, init [--clear], mount, status,
# commit, discard, umount, validate, gc. Needs root.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs fuser
testRequireRoot

clBase=$(testTmpDir)
STST_CONFDIR=$clBase/conf.d
STST_FSTAB=$clBase/fstab
STST_FUNCTIONS=none
export STST_CONFDIR STST_FSTAB STST_FUNCTIONS
mkdir -p "$STST_CONFDIR" "$clBase/target"
: >"$STST_FSTAB"
cat >"$STST_CONFDIR/stst" <<EOT
STST_RUN=$clBase/run
EOT
cat >"$STST_CONFDIR/stst.src" <<EOT
STST_SOURCE=$clBase/store
STST_TARGET=$clBase/target
STST_STORE=squashfs
STST_SQUASHFS_OPTS="-force-uid root -force-gid root"
EOT

clRun() {
	# shellcheck disable=SC2086
	$STST_SHELL "$TEST_TOPDIR/sbin/stst" "$@"
}

# clStatus <field> [<stack>]
clStatus() {
	clRun status "${2:-src}" 2>/dev/null | sed -n "s/^$1 *//p"
}

assertEq src "$(clRun list)" "list"

echo A >"$clBase/target/file"
assertStatus 0 "init" clRun init src
assertEq 00001 "$(clStatus current)" "current after init"
assertEq A "$(cat "$clBase/target/file")" "init keeps the tree"
assertStatus 1 "second init" clRun init src

assertStatus 0 "mount" clRun mount src
assertEq "generation 00001 with upper tmpfs" "$(clStatus mounted)" "status mounted"
assertEq no "$(clStatus changes)" "no changes"
assertStatus 1 "init of a mounted stack" clRun init src

echo B >"$clBase/target/file"
assertEq yes "$(clStatus changes)" "changes"
assertStatus 0 "commit" clRun commit src
assertEq 00002 "$(clStatus current)" "current after commit"
assertEq B "$(cat "$clBase/target/file")" "content after commit"
assertStatus 0 "commit --force" clRun commit src --force
assertEq 00003 "$(clStatus current)" "commit --force"
assertStatus 1 "unknown option" clRun commit src --doesnotexist

echo C >"$clBase/target/file"
assertStatus 0 "discard" clRun discard src
assertEq B "$(cat "$clBase/target/file")" "discard discards"
assertEq 00003 "$(clStatus current)" "discard does not commit"

assertStatus 0 "validate" clRun validate src
assertStatus 0 "gc" clRun gc src
assertStatus 0 "umount" clRun umount src
assertEq no "$(clStatus mounted)" "after umount"
assertStatus 1 "unknown stack" clRun status doesnotexist

# --- init --clear ------------------------------------------------------

mkdir -p "$clBase/target2/sub"
echo D >"$clBase/target2/file"
echo E >"$clBase/target2/.hidden"
echo F >"$clBase/target2/sub/file"
cat >"$STST_CONFDIR/stst.clr" <<EOT
STST_SOURCE=$clBase/store2
STST_TARGET=$clBase/target2
STST_STORE=squashfs
EOT

# Refused while another file system is mounted below the tree.
mount -t tmpfs none "$clBase/target2/sub"
assertStatus 1 "init --clear with a mount below" clRun init clr --clear
assertEq - "$(clStatus current clr)" "no generation after refusal"
umount "$clBase/target2/sub"

assertStatus 0 "init --clear" clRun init clr --clear
assertEq 00001 "$(clStatus current clr)" "current after init --clear"
assertEq "" "$(ls -A "$clBase/target2")" "tree is empty"
assertStatus 0 "mount after init --clear" clRun mount clr
assertEq D "$(cat "$clBase/target2/file")" "content from the generation"
assertEq E "$(cat "$clBase/target2/.hidden")" "hidden file in the generation"
assertEq F "$(cat "$clBase/target2/sub/file")" "subdirectory in the generation"
assertStatus 0 "umount clr" clRun umount clr
assertStatus 1 "unknown option for init" clRun init clr --doesnotexist

testDone
