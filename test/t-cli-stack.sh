# shellcheck shell=sh
#
# sbin/stst mit einem echten Stapel: list, init, mount, status, commit,
# discard, umount, validate, gc. Braucht root.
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

clStatus() {
	clRun status src 2>/dev/null | sed -n "s/^$1 *//p"
}

assertEq src "$(clRun list)" "list"

echo A >"$clBase/target/datei"
assertStatus 0 "init" clRun init src
assertEq 00001 "$(clStatus current)" "current nach init"
assertStatus 1 "zweites init" clRun init src

assertStatus 0 "mount" clRun mount src
assertEq "generation 00001 with upper tmpfs" "$(clStatus mounted)" "status mounted"
assertEq no "$(clStatus changes)" "keine Änderungen"
assertStatus 1 "init bei gemountetem Stapel" clRun init src

echo B >"$clBase/target/datei"
assertEq yes "$(clStatus changes)" "Änderungen"
assertStatus 0 "commit" clRun commit src
assertEq 00002 "$(clStatus current)" "current nach commit"
assertEq B "$(cat "$clBase/target/datei")" "Inhalt nach commit"
assertStatus 0 "commit --force" clRun commit src --force
assertEq 00003 "$(clStatus current)" "commit --force"
assertStatus 1 "unbekannte Option" clRun commit src --gibtsnicht

echo C >"$clBase/target/datei"
assertStatus 0 "discard" clRun discard src
assertEq B "$(cat "$clBase/target/datei")" "discard verwirft"
assertEq 00003 "$(clStatus current)" "discard committet nicht"

assertStatus 0 "validate" clRun validate src
assertStatus 0 "gc" clRun gc src
assertStatus 0 "umount" clRun umount src
assertEq no "$(clStatus mounted)" "nach umount"
assertStatus 1 "unbekannter Stapel" clRun status gibtsnicht

testDone
