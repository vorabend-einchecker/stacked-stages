# shellcheck shell=sh
#
# Root stack: kernel command line, stst-init in a fake root as PID 1 (new
# mount and PID namespace), export-as kernel-cmdline. Power loss patterns
# are tested on real hardware; these tests cover the happy path and the
# fallbacks.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore
# shellcheck source=../lib/stst/root.sh
. "$STST_LIBDIR/root.sh"

rtDir=$(testTmpDir)
STST_CMDLINE_FILE=$rtDir/cmdline

# --- Kernel command line ------------------------------------------------

printf '%s\n' 'BOOT_IMAGE=/vmlinuz ro quiet init=/sbin/stst-init stst.root=store=plain,upper.opts=size=50%|mode=0755 stst.onerror=shell *' >"$STST_CMDLINE_FILE"
assertEq 'store=plain,upper.opts=size=50%|mode=0755' "$(rootParam stst.root)" "stst.root"
assertEq shell "$(rootParam stst.onerror)" "stst.onerror"
assertStatus 0 "parameter without value" rootParam quiet
assertStatus 1 "missing parameter" rootParam stst.init
assertStatus 1 "no glob expansion" rootParam '*x'
assertStatus 1 "active" rootInactive

printf 'ro stst.root=store=plain stst=off\n' >"$STST_CMDLINE_FILE"
assertEq stst=off "$(rootInactive)" "stst=off"
printf 'ro stst.root=store=plain overlay=disable\n' >"$STST_CMDLINE_FILE"
assertEq overlay=disable "$(rootInactive)" "overlay=disable"
printf 'ro stst.root=store=plain stst.mode=maint\n' >"$STST_CMDLINE_FILE"
assertEq stst.mode=maint "$(rootInactive)" "maint"
printf 'ro init=/sbin/stst-init\n' >"$STST_CMDLINE_FILE"
assertEq 'no stst.root=' "$(rootInactive)" "no stst.root="

# --- Mount points to move -----------------------------------------------

cat >"$rtDir/mountinfo" <<'MI'
20 1 8:1 / / rw - ext4 /dev/sda1 rw
21 20 0:5 / /dev rw - devtmpfs dev rw
22 21 0:6 / /dev/pts rw - devpts devpts rw
23 20 0:7 / /proc rw - proc proc rw
24 20 0:8 / /.stst-mnt rw - tmpfs stst-mnt rw
25 24 0:9 / /.stst-mnt/rw rw - tmpfs stst-upper:root rw
MI
assertEq '/dev /proc' "$(STST_MOUNTINFO=$rtDir/mountinfo rootMountsToTake | tr '\n' ' ' | sed 's/ $//')" \
	"mounts to move"
STST_MOUNTINFO=$rtDir/mountinfo
assertStatus 0 "root rw" rootIsRw /
assertStatus 1 "no mount" rootIsRw /nowhere
unset STST_MOUNTINFO

# --- export-as kernel-cmdline -------------------------------------------

rtStst() {
	# shellcheck disable=SC2086
	$STST_SHELL "$TEST_TOPDIR/sbin/stst" "$@"
}
rtOut=$(rtStst export-as kernel-cmdline -o store=plain / / 2>&1)
case $rtOut in
'init=/sbin/stst-init stst.root=name=root,store=plain,upper=tmpfs,upper.opts=mode=0755,'*) ;;
*) testFail "export-as kernel-cmdline: $rtOut" ;;
esac
case $rtOut in
*lower=* | *upper.path=*) testFail "export-as kernel-cmdline exports lower/upper.path: $rtOut" ;;
esac
assertStatus 1 "export-as kernel-cmdline for another stack" \
	rtStst export-as kernel-cmdline -o store=plain /x /y

assertStatus 1 "store=plain outside the root stack" \
	rtStst export-as fstab -o store=plain /x /y

# --- Boot in a fake root ------------------------------------------------

testRequire unshare chroot timeout
testRequireRoot

# rtBoot <cmdline>: boot the test init, results in $rtRes.
rtBoot() {
	rtRes=$(testTmpDir)
	# shellcheck disable=SC2086
	timeout 60 unshare -m -p -f $STST_SHELL "$TEST_TOPDIR/test/root-boot.sh" \
		"$rtRes" "$TEST_TOPDIR" "$STST_SHELL" "stst.init=/testinit $1" arg1 arg2 \
		>"$rtRes/console" 2>&1
	if [ ! -e "$rtRes/done" ]; then
		testFail "boot with '$1' did not reach the init"
		sed 's/^/    /' "$rtRes/console" >&2
		return 1
	fi
}

# rtRoot: "<fstype> <source> <ro|rw>" of /, as the init saw it.
rtRoot() {
	awk '$5 == "/" { for (i = 7; $i != "-"; i++); split($6, o, ","); r = $(i + 1) " " $(i + 2) " " o[1] } END { print r }' "$rtRes/mountinfo"
}

if rtBoot 'stst.root=store=plain'; then
	assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "active: root is the overlay"
	assertEq 'arg1 arg2' "$(cat "$rtRes/args")" "active: init arguments"
	assertEq yes "$(cat "$rtRes/written" 2>/dev/null)" "active: root writable"
	assertEq '' "$(cat "$rtRes/lower-written" 2>/dev/null)" "active: lower untouched"
	grep -q '^managed-by=stst-init$' "$rtRes/record" || testFail "active: runtime record"
	grep -q ' /.stst-mnt/lower ro,' "$rtRes/mountinfo" || testFail "active: lower read-only"
	grep -q ' /.stst-mnt/rw rw,' "$rtRes/mountinfo" || testFail "active: upper visible"
	grep -q ' /usr ' "$rtRes/mountinfo" || testFail "active: /usr moved"
	grep -q '^generation *plain (in place)$' "$rtRes/info" || testFail "active: stst info /: $(cat "$rtRes/info")"
	grep -q '^current' "$rtRes/info" && testFail "active: stst info / shows pointers"
fi

if rtBoot 'stst.root=store=plain,upper.opts=nonsense'; then
	assertEq 'tmpfs fakeroot rw' "$(rtRoot)" "failure: original root, rw again"
	assertEq yes "$(cat "$rtRes/written" 2>/dev/null)" "failure: root writable"
	grep -q 'booting the original root' "$rtRes/console" || testFail "failure: message"
	grep -q '.stst-mnt' "$rtRes/mountinfo" && testFail "failure: leftovers below /.stst-mnt"
fi

if rtBoot 'stst=off stst.root=store=plain'; then
	assertEq 'tmpfs fakeroot rw' "$(rtRoot)" "inactive: original root"
	grep -q 'inactive (stst=off)' "$rtRes/console" || testFail "inactive: message"
fi

testDone
