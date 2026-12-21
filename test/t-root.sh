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
assertStatus 1 "maint is not inactive (it folds first)" rootInactive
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

assertStatus 1 "delta.format other than squashfs" \
	rtStst export-as kernel-cmdline -o store=plain,delta.format=dir / /
assertStatus 1 "store=plain outside the root stack" \
	rtStst export-as fstab -o store=plain /x /y

# --- Check of the root file system --------------------------------------

assertEq 'clean repaired reboot reboot failed failed unable failed failed' \
	"$(for rtRc in 0 1 2 3 4 6 8 12 16; do fsckEval $rtRc; done | tr '\n' ' ' | sed 's/ $//')" "exit codes of fsck"
assertEq f2fs "$(fsckPluginFor f2fs)" "fsck plugin for f2fs"
assertEq default "$(fsckPluginFor ext4)" "fsck plugin for other types"
assertStatus 1 "invalid fsck value" \
	rtStst export-as kernel-cmdline -o store=plain,fsck=yes / /

# The programs copied for the check of the unmounted file system.
mkdir -p "$rtDir/copy/bin"
if fsckCopy "$rtDir/copy" sh && fsckCopy "$rtDir/copy" mount; then
	if [ "$(id -u)" = 0 ]; then
		assertEq ok "$(chroot "$rtDir/copy" /bin/sh -c 'mount --version; [ $? -ne 127 ] && echo ok' 2>/dev/null | tail -n 1)" \
			"copied programs run"
	fi
else
	testFail "fsckCopy"
fi

# rtFsck <mode> <command line> <exit code>...: run fsckMain with a fsck that
# returns the exit codes one after the other. Prints the calls and the
# result.
mkdir "$rtDir/sbin"
cat >"$rtDir/sbin/fsck.testfs" <<'FS'
#!/bin/sh
echo "fsck $*" >>"$RT_LOG"
read -r rc <"$RT_CODES"
sed -i 1d "$RT_CODES"
exit "$rc"
FS
chmod 0755 "$rtDir/sbin/fsck.testfs"
# shellcheck disable=SC2034,SC2317,SC2329
rtFsck() {
	(
		RT_LOG=$rtDir/fsck.log
		RT_CODES=$rtDir/fsck.codes
		export RT_LOG RT_CODES
		PATH=$rtDir/sbin:$PATH
		: >"$RT_LOG"
		printf '%s\n' "$2" >"$STST_CMDLINE_FILE"
		rtMode=$1
		shift 2
		printf '%s\n' "$@" >"$RT_CODES"
		fsckRoot() {
			fsckDev=/dev/x
			fsckType=testfs
		}
		rootIsRw() { return 1; }
		rootLog() { :; }
		fsckForceDone() { :; }
		fsckReboot() { echo reboot >>"$RT_LOG"; }
		fsckMain "$rtMode" >/dev/null 2>&1
		echo "$fsckResult" >>"$RT_LOG"
		tr '\n' ';' <"$RT_LOG"
	)
}
assertEq 'fsck -p /dev/x;clean;' "$(rtFsck auto ro 0)" "fsck: clean"
assertEq 'fsck -p -f /dev/x;clean;' "$(rtFsck force ro 0)" "fsck=force"
assertEq 'fsck -p -f /dev/x;repaired;' "$(rtFsck auto 'ro forcefsck' 1)" "forcefsck, repaired"
assertEq 'off;' "$(rtFsck off 'ro forcefsck' 0)" "fsck=off wins"
assertEq 'fsck -p /dev/x;fsck -p -f /dev/x;reboot;failed;' "$(rtFsck auto ro 3 0)" \
	"reboot after a clean second run"
assertEq 'fsck -p /dev/x;fsck -p -f /dev/x;failed;' "$(rtFsck auto ro 3 3)" \
	"no reboot if the repair does not last"
assertEq 'fsck -p /dev/x;failed;' "$(rtFsck auto ro 4)" "fsck: not repaired"
assertEq 'fsck -p /dev/x;unable;' "$(rtFsck auto ro 8)" "fsck: not possible"

# --- Boot in a fake root ------------------------------------------------

testRequire unshare chroot timeout
testRequireRoot

# rtFresh: a new, empty fake root in $rtFake, kept from boot to boot.
rtFresh() {
	rtFake=$(testTmpDir)
	mount -t tmpfs -o mode=0755 fakeroot "$rtFake" || exit 1
	mkdir -p "$rtFake/etc"
	# For signal.owner=root.
	echo 'root:x:0:0:root:/root:/bin/sh' >"$rtFake/etc/passwd"
	echo 'root:x:0:' >"$rtFake/etc/group"
}

# rtBoot <cmdline> [crash]: boot the test init in $rtFake, results in
# $rtRes. With "crash", the boot is expected to end before the init (a
# fault injected into stst-init). $rtScript, if set, runs in the booted
# system.
rtBoot() {
	rtRes=$(testTmpDir)
	[ -n "${rtScript:-}" ] && printf '%s\n' "$rtScript" >"$rtRes/script"
	# shellcheck disable=SC2086
	timeout 60 unshare -m -p -f $STST_SHELL "$TEST_TOPDIR/test/root-boot.sh" \
		"$rtRes" "$rtFake" "$TEST_TOPDIR" "$STST_SHELL" "stst.init=/testinit $1" arg1 arg2 \
		>"$rtRes/console" 2>&1
	if [ "${2:-}" = crash ]; then
		[ -e "$rtRes/done" ] && testFail "boot with '$1' did not crash"
		return 0
	fi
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

# rtConsole <pattern> <what>: the console shows <pattern>.
rtConsole() {
	grep -q -- "$1" "$rtRes/console" || {
		testFail "$2: console without '$1'"
		sed 's/^/    /' "$rtRes/console" >&2
	}
}

# rtDeltas: deltas in the fake root, by number.
rtDeltas() {
	(cd "$rtFake" && for f in .stst-delta.*; do
		case $f in *.checksum) continue ;; esac
		[ -e "$f" ] && printf '%s ' "${f#.stst-delta.}"
	done)
}

rtFresh
if rtBoot 'stst.root=store=plain,commit=manual'; then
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

rtFresh
if rtBoot 'stst.root=store=plain,commit=manual,upper.opts=nonsense'; then
	assertEq 'tmpfs fakeroot rw' "$(rtRoot)" "failure: original root, rw again"
	assertEq yes "$(cat "$rtRes/written" 2>/dev/null)" "failure: root writable"
	rtConsole 'booting the original root' "failure"
	grep -q '.stst-mnt' "$rtRes/mountinfo" && testFail "failure: leftovers below /.stst-mnt"
fi

# The default mode by name, and a typing error in it.
if rtBoot 'stst.mode=stacked stst.root=store=plain,commit=manual'; then
	assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "stst.mode=stacked"
	grep -q 'Unknown stst.mode' "$rtRes/console" && testFail "stst.mode=stacked: warning"
fi
if rtBoot 'stst.mode=mait stst.root=store=plain,commit=manual'; then
	assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "unknown stst.mode: stacked"
	rtConsole 'Unknown stst.mode=mait' "unknown stst.mode"
fi

rtFresh
if rtBoot 'stst=off stst.root=store=plain,commit=manual'; then
	assertEq 'tmpfs fakeroot rw' "$(rtRoot)" "inactive: original root"
	rtConsole 'inactive (stst=off)' "inactive"
fi

# --- Commit of the root stack: checkpoint at shutdown, fold at boot -----

# The shutdown: what OpenRC does with the service stst-checkpoint.
rtCheckpoint='RC_SVCNAME=stst-checkpoint RC_GOINGDOWN=YES sh -c "yesno() { [ \"\$1\" = YES ]; }; . /src/openrc/stst-checkpoint.initd; start"; echo "checkpoint=$?" >/results/checkpoint'

rtFresh
echo gone >"$rtFake/etc/gone"
echo old >"$rtFake/etc/changed"
# Changed later with the same size and time, e.g. by a clock that went back
# after a power loss: the fold has to take them over.
echo 1111 >"$rtFake/etc/quiet"
echo 1111 >"$rtFake/etc/loud"
touch -d '2020-01-01 00:00:00' "$rtFake/etc/quiet" "$rtFake/etc/loud"
rtSame='echo 2222 >/etc/FILE; touch -d "2020-01-01 00:00:00" /etc/FILE'

rtScript="echo new >/etc/new; echo changed >/etc/changed; rm /etc/gone; mkdir -p /var/x; $(echo "$rtSame" | sed 's/FILE/quiet/g'); $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=shutdown'; then
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "checkpoint: service"
	assertEq '00001 ' "$(rtDeltas)" "checkpoint: delta written"
	[ -e "$rtFake/etc/new" ] && testFail "checkpoint: changed the root file system"
	[ -e "$rtFake/etc/gone" ] || testFail "checkpoint: removed from the root file system"
	unsquashfs -l "$rtFake/.stst-delta.00001" | grep -q 'stst-mnt' &&
		testFail "checkpoint: /.stst-mnt in the delta"
	[ -e "$rtFake/.stst-delta.00001.checksum" ] &&
		testFail "checkpoint: content comparison marked without signal file"
fi

# Fold at the next boot, with the root mounted read-only by the kernel;
# no checkpoint without commit=shutdown.
rtScript="echo more >/etc/more; $rtCheckpoint"
if rtBoot 'ro stst.root=store=plain,commit=manual'; then
	rtConsole 'Folding .stst-delta.00001' "fold"
	assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "fold: then the stack"
	assertEq new "$(cat "$rtFake/etc/new" 2>/dev/null)" "fold: new file"
	assertEq changed "$(cat "$rtFake/etc/changed" 2>/dev/null)" "fold: changed file"
	[ -e "$rtFake/etc/gone" ] && testFail "fold: whiteout"
	[ -d "$rtFake/var/x" ] || testFail "fold: new directory"
	assertEq '' "$(rtDeltas)" "fold: delta removed, no new checkpoint"
	[ -e "$rtFake/.stst-tmp" ] && testFail "fold: /.stst-tmp left"
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "no checkpoint: service"
	assertEq 2222 "$(cat "$rtFake/etc/quiet")" "fold: same size and time"
	grep -q 'Comparing file contents' "$rtRes/console" && testFail "fold: content comparison without --force"
fi

# fold.checksum=off: size and time only.
rtScript="$(echo "$rtSame" | sed 's/FILE/quiet/g; s/2222/3333/g'); echo other >/etc/new; $rtCheckpoint"
rtBoot 'stst.root=store=plain' && assertEq '00001 ' "$(rtDeltas)" "fold.checksum=off: delta"
rtScript=
if rtBoot 'stst.root=store=plain,commit=manual,fold.checksum=off'; then
	assertEq other "$(cat "$rtFake/etc/new")" "fold.checksum=off: folded"
	assertEq 2222 "$(cat "$rtFake/etc/quiet")" "fold.checksum=off: same size and time left out"
fi

# Leftovers of a checkpoint interrupted by a power loss, without any delta.
rtScript=
for rtLeft in part checksum; do
	mount -o remount,rw "$rtFake" && echo left >"$rtFake/.stst-delta.00003.$rtLeft"
	if rtBoot 'ro stst.root=store=plain,commit=manual'; then
		rtConsole 'Removing the leftovers' "leftover .$rtLeft"
		assertEq '' "$(cd "$rtFake" && ls -d .stst-delta.* 2>/dev/null)" "leftover .$rtLeft removed"
		assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "leftover .$rtLeft: then the stack"
	fi
done

# The checkpoint is the last to need the swap: files are switched off after
# it, here also after a failed one.
rtScript="STST_ETC=/tmp/etc; STST_SWAPS=/tmp/swaps; export STST_ETC STST_SWAPS; mkdir -p /tmp/etc/init.d
printf '/x\\tfile\\t9\\t0\\t-1\\n' >/tmp/swaps
printf '#!/bin/sh\\nls /.stst-mnt/lower/.stst-delta.* >/results/swapstop; echo \"\$*\" >>/results/swapstop\\n' >/tmp/etc/init.d/swap
chmod +x /tmp/etc/init.d/swap"
rtSwap=$rtScript
rtScript="$rtSwap; echo x >/etc/x; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=shutdown'; then
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "swap file: service"
	assertEq '/.stst-mnt/lower/.stst-delta.00001 --quiet --nodeps stop' \
		"$(tr '\n' ' ' <"$rtRes/swapstop" | sed 's/ $//')" "swap file: stopped after the delta"
fi
rtScript="$rtSwap; echo x >/etc/x; umount -l /.stst-mnt/rw; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=shutdown'; then
	assertEq 'checkpoint=1' "$(cat "$rtRes/checkpoint")" "swap file: failure is passed on"
	grep -q nodeps "$rtRes/swapstop" || testFail "swap file: not stopped after a failed checkpoint"
fi

# If localmount has unmounted the upper at shutdown, the checkpoint reports
# it instead of writing an empty delta.
rtScript="echo x >/etc/x; umount -l /.stst-mnt/rw; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=shutdown'; then
	assertEq 'checkpoint=1' "$(cat "$rtRes/checkpoint")" "unmounted upper: service fails"
	grep -q 'localmount must not stop' "$rtRes/script.out" || testFail "unmounted upper: hint"
	assertEq '' "$(rtDeltas)" "unmounted upper: no delta"
fi

# A commit signal instead of commit=shutdown; the -once file stays out.
rtScript="echo signal >/etc/signal; touch /.stst-commit-once; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=manual'; then
	assertEq '00001 ' "$(rtDeltas)" "signal: delta written"
	unsquashfs -l "$rtFake/.stst-delta.00001" | grep -q 'commit-once' &&
		testFail "signal: -once file in the delta"
	[ -e "$rtFake/.stst-delta.00001.checksum" ] &&
		testFail "signal: delta marked for content comparison"
fi

# Crash after rsync, before the delta is deleted: the delta stays, the
# next boot folds it again.
rtScript=
mount -o remount,rw "$rtFake" && echo stale >"$rtFake/.stst-delta.00007.part"
# Exported explicitly: busybox ash 1.31 does not pass assignments in
# front of a function call on to child processes.
export STST_FAULT=foldDone
rtBoot 'stst.root=store=plain,commit=manual' crash
unset STST_FAULT
assertEq '00001 ' "$(rtDeltas)" "crash: delta kept"

# Failing fold: the stack runs with the delta as layer above the root
# file system.
export STST_FAULT_FAIL=fold
rtBoot 'stst.root=store=plain,commit=manual'
rtOk=$?
unset STST_FAULT_FAIL
if [ $rtOk -eq 0 ]; then
	rtConsole 'Pending deltas as lower layers' "failed fold"
	assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "failed fold: stack"
	grep -q '/.stst-mnt/.stst-delta.00001 ' "$rtRes/mountinfo" || testFail "failed fold: delta layer"
	grep -q '^deltas *00001' "$rtRes/info" || testFail "failed fold: stst info"
	assertEq '00001 ' "$(rtDeltas)" "failed fold: delta kept"
fi

# No rsync at all: reported before anything is changed, the delta stays.
export RB_NO_RSYNC=1
rtBoot 'stst.root=store=plain,commit=manual'
rtOk=$?
unset RB_NO_RSYNC
if [ $rtOk -eq 0 ]; then
	rtConsole 'rsync not found' "no rsync"
	rtConsole 'Fold not started' "no rsync"
	assertEq 'overlay stst:root@plain rw' "$(rtRoot)" "no rsync: stack"
	assertEq '00001 ' "$(rtDeltas)" "no rsync: delta kept"
	[ -e "$rtFake/.stst-tmp" ] && testFail "no rsync: /.stst-tmp left"
fi

# stst=off keeps still, also with a pending delta.
if rtBoot 'stst=off stst.root=store=plain,commit=manual'; then
	assertEq '00001 ' "$(rtDeltas)" "off: delta untouched"
fi

# Maintenance folds first, then runs without the stack.
if rtBoot 'stst.mode=maint stst.root=store=plain,commit=manual'; then
	rtConsole 'Folding .stst-delta.00001' "maint: fold"
	assertEq 'tmpfs fakeroot rw' "$(rtRoot)" "maint: original root"
	assertEq signal "$(cat "$rtFake/etc/signal" 2>/dev/null)" "maint: folded"
	assertEq '' "$(rtDeltas)" "maint: delta and .part removed"
	[ -e "$rtFake/.stst-commit-once" ] && testFail "maint: -once file folded"
fi

# stst commit with commit=manual: a request for the next shutdown, carried
# out only with changes.
rtScript="/src/sbin/stst commit /; /src/sbin/stst info / >/results/info-req; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=manual'; then
	grep -q '^requested *once$' "$rtRes/info-req" || testFail "request: stst info: $(cat "$rtRes/info-req")"
	grep -q 'Checkpoint requested for the next shutdown (once)' "$rtRes/script.out" || testFail "request: message"
	assertEq '' "$(rtDeltas)" "request without changes: no delta"
fi

# stst commit --force: delta with marker, the fold compares contents and
# takes over a change with the same size and time.
rtScript="$(echo "$rtSame" | sed 's/FILE/loud/g'); /src/sbin/stst commit / --force; /src/sbin/stst commit /; /src/sbin/stst info / >/results/info-req; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=manual'; then
	grep -q '^requested *force$' "$rtRes/info-req" || testFail "force: not lowered to once"
	assertEq '00001 ' "$(rtDeltas)" "force: delta written"
	[ -e "$rtFake/.stst-delta.00001.checksum" ] || testFail "force: marker"
fi
rtScript="$rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=manual'; then
	rtConsole 'Comparing file contents (fold.checksum=auto)' "force: content comparison"
	assertEq 2222 "$(cat "$rtFake/etc/loud")" "force: same size and time taken over"
	[ -e "$rtFake/.stst-delta.00001.checksum" ] && testFail "force: marker left"
	assertEq '' "$(rtDeltas)" "force: request gone after the checkpoint"
fi

# Started by hand, the service must fail: OpenRC would skip it at shutdown.
rtScript=$(printf '%s' "$rtCheckpoint" | sed 's/RC_GOINGDOWN=YES/RC_GOINGDOWN=/')
if rtBoot 'stst.root=store=plain,commit=shutdown'; then
	assertEq 'checkpoint=1' "$(cat "$rtRes/checkpoint")" "by hand: service fails"
	assertEq '' "$(rtDeltas)" "by hand: no delta"
fi

# --force without changes: an empty delta, reported.
rtScript="/src/sbin/stst commit / --force; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=manual'; then
	grep -q 'the forced checkpoint is empty' "$rtRes/script.out" || testFail "empty force: message"
	assertEq '00001 ' "$(rtDeltas)" "empty force: delta written"
fi

# stst discard is a request, too: nothing changes while the system runs, and
# the next shutdown saves nothing. umount.stst refuses the root stack, with
# every commit=. (umount / would only make the overlay read-only.)
# rtKept <description>: the stack is still complete.
rtKept() {
	assertEq 'overlay,rw tmpfs,rw' "$(tr '\n' ' ' <"$rtRes/mounts" | sed 's/ $//')" "$1: still mounted"
	assertEq yes "$(cat "$rtRes/rw" 2>/dev/null)" "$1: still writable"
	grep -q '^managed-by *stst-init$' "$rtRes/info-req" || testFail "$1: stst info: $(cat "$rtRes/info-req")"
}
rtLook='awk '\''$5 == "/" || $5 == "/.stst-mnt/rw" { for (i = 7; $i != "-"; i++); split($(i + 3), o, ","); print $(i + 1) "," o[1] }'\'' /proc/self/mountinfo | sort >/results/mounts
echo x >/etc/rw && echo yes >/results/rw
/src/sbin/stst info / >/results/info-req'
rtFresh
rtScript="echo x >/etc/pkg; /src/sbin/stst discard /; echo \"\$?\" >/results/status
$rtLook
[ -e /etc/pkg ] && echo yes >/results/pkg
$rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=shutdown'; then
	assertEq 0 "$(cat "$rtRes/status")" "discard: status"
	rtKept "discard"
	assertEq yes "$(cat "$rtRes/pkg" 2>/dev/null)" "discard: changes stay until the shutdown"
	grep -q '^requested *discard$' "$rtRes/info-req" || testFail "discard: stst info: $(cat "$rtRes/info-req")"
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "discard: service"
	assertEq '' "$(rtDeltas)" "discard: no delta"
fi
for rtMode in shutdown manual; do
	rtFresh
	rtScript="echo x >/etc/pkg; ln -s /src/sbin/stst /tmp/umount.stst
/tmp/umount.stst /; echo \"\$?\" >/results/status
$rtLook"
	if rtBoot "stst.root=store=plain,commit=$rtMode"; then
		assertEq 32 "$(cat "$rtRes/status")" "umount.stst /, commit=$rtMode: refused"
		rtKept "umount.stst /, commit=$rtMode"
		grep -q 'cannot be unmounted' "$rtRes/script.out" || testFail "umount.stst /, commit=$rtMode: message"
	fi
done

# --- Signal files of the root stack --------------------------------------

# rtShutdown <options> <change> <expected deltas> <description>: one
# session with a change and a shutdown; /etc/stamp gets the change.
rtShutdown() {
	rtScript="$2; $rtCheckpoint"
	rtBoot "stst.root=store=plain,$1" || return
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "$4: service"
	assertEq "$3" "$(rtDeltas)" "$4: delta"
}

# Created in maintenance, i.e. in the root file system: -once never acts,
# the next start removes it, stacked or maint, also from a read-only root.
for rtFirst in '' 'ro ' 'stst.mode=maint '; do
	rtFresh
	touch "$rtFake/.stst-nocommit-once" "$rtFake/.stst-commit-once" "$rtFake/.stst-commit-always"
	rtScript=
	if rtBoot "${rtFirst}stst.root=store=plain"; then
		for rtFile in commit-once nocommit-once; do
			[ -e "$rtFake/.stst-$rtFile" ] && testFail "$rtFile, boot '$rtFirst': still there"
		done
		[ -e "$rtFake/.stst-commit-always" ] || testFail "commit-always, boot '$rtFirst': removed"
		[ "$rtFirst" != 'ro ' ] || rtConsole 'Removing -once signal files' "drop"
	fi
done
rtFresh
touch "$rtFake/.stst-nocommit-once"
rtShutdown commit=shutdown 'echo 1 >/etc/stamp' '00001 ' "nocommit-once from maintenance"
rtFresh
touch "$rtFake/.stst-commit-once"
rtShutdown commit=manual 'echo 1 >/etc/stamp' '' "commit-once from maintenance"
# stst=off touches nothing.
mount -o remount,rw "$rtFake" && touch "$rtFake/.stst-commit-once"
rtScript=
if rtBoot 'stst=off stst.root=store=plain'; then
	[ -e "$rtFake/.stst-commit-once" ] || testFail "commit-once: removed with stst=off"
fi

# Created in the running system: -once acts once.
rtFresh
rtShutdown commit=shutdown 'touch /.stst-nocommit-once; echo 1 >/etc/stamp' '' "nocommit-once"
rtShutdown commit=shutdown 'echo 1 >/etc/stamp' '00001 ' "after nocommit-once"

# Created in the running system: -always stays in effect until removed.
rtFresh
rtShutdown commit=manual 'touch /.stst-commit-always; echo 1 >/etc/stamp' '00001 ' "commit-always"
rtShutdown commit=manual 'echo 2 >/etc/stamp' '00001 ' "commit-always, second shutdown"
[ -e "$rtFake/.stst-commit-always" ] || testFail "commit-always: not folded"
rtShutdown commit=manual 'rm /.stst-commit-always; /src/sbin/stst commit /' '00001 ' "commit-always removed"
rtShutdown commit=manual 'echo 3 >/etc/stamp' '' "after commit-always"
assertEq 2 "$(cat "$rtFake/etc/stamp")" "commit-always: content"

# nocommit-always suppresses also its own commit, unless requested.
rtShutdown commit=shutdown 'touch /.stst-nocommit-always; /src/sbin/stst commit /' '00001 ' "nocommit-always, requested"
rtShutdown commit=shutdown 'echo 4 >/etc/stamp' '' "nocommit-always"
rtShutdown commit=shutdown 'echo 4 >/etc/stamp' '' "nocommit-always, second shutdown"

# Commands win over commit= and all signal files, the last command wins.
rtCommit='/src/sbin/stst commit /'
rtDiscard='/src/sbin/stst discard /'
rtFresh
rtShutdown commit=shutdown "echo 1 >/etc/stamp; $rtCommit; $rtDiscard" '' "commit, discard"
rtShutdown commit=shutdown "echo 1 >/etc/stamp; $rtCommit --force; $rtDiscard" '' "commit --force, discard"
rtShutdown commit=shutdown "echo 1 >/etc/stamp; touch /.stst-commit-once /.stst-commit-always; $rtDiscard" '' \
	"commit signal files, discard"
rtShutdown commit=shutdown 'echo 1 >/etc/stamp' '00001 ' "discard acts once"
rtShutdown commit=manual "echo 2 >/etc/stamp; $rtDiscard; $rtCommit" '00001 ' "discard, commit"
rtShutdown commit=manual "echo 3 >/etc/stamp; $rtCommit --force; $rtDiscard; $rtCommit" '00001 ' \
	"force, discard, commit"
[ -e "$rtFake/.stst-delta.00001.checksum" ] && testFail "force, discard, commit: still force"

# Hooks. A full upper truncates the dependency cache of OpenRC; the hook
# removes it, also from the root file system (with the fold).
rtHooks=/etc/stst/hooks/preCheckpoint
rtFull='mkdir -p /run/openrc; seq 20000 >/run/openrc/deptree; echo x >/run/openrc/depconfig
dd if=/dev/zero of=/fill bs=64k 2>/dev/null
cp /run/openrc/dep* /var/cache/rc/; stat -c %s /var/cache/rc/deptree >/results/size
export RC_CACHEDIR=/var/cache/rc'
rtFresh
mkdir -p "$rtFake$rtHooks" "$rtFake/var/cache/rc"
cp "$TEST_TOPDIR/hooks/preCheckpoint/50-openrc-deptree" "$rtFake$rtHooks/"
echo good >"$rtFake/var/cache/rc/deptree"
echo good >"$rtFake/var/cache/rc/depconfig"
rtScript="$rtFull; $rtCheckpoint"
if rtBoot 'stst.root=store=plain,upper.opts=size=1m'; then
	[ "$(cat "$rtRes/size")" -lt 100000 ] || testFail "deptree hook: upper not full"
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "deptree hook: service"
	grep -q 'removing the dependency cache' "$rtRes/script.out" || testFail "deptree hook: message"
fi
# The next boot folds. Now the copy is complete and must stay.
rtScript="ls /var/cache/rc >/results/cache; rm /fill
$(echo "$rtFull" | grep -v '^dd'); $rtCheckpoint"
if rtBoot 'stst.root=store=plain,upper.opts=size=1m'; then
	assertEq '' "$(cat "$rtRes/cache")" "deptree hook: cache gone after the fold"
	assertEq 'checkpoint=0' "$(cat "$rtRes/checkpoint")" "deptree hook: service, complete copy"
fi
rtScript='wc -l </var/cache/rc/deptree >/results/cache'
if rtBoot 'stst.root=store=plain,commit=manual'; then
	assertEq 20000 "$(cat "$rtRes/cache")" "deptree hook: complete copy kept"
fi

# The hooks also run without changes, but not without a checkpoint.
rtFresh
mkdir -p "$rtFake$rtHooks"
# A failing hook is only a warning.
printf '#!/bin/sh\necho "$STST_ACTION" >/etc/hooked\nexit 3\n' >"$rtFake$rtHooks/10-create"
chmod 0755 "$rtFake$rtHooks/10-create"
rtScript="$rtCheckpoint"
if rtBoot 'stst.root=store=plain,commit=manual'; then
	assertEq '' "$(rtDeltas)" "hook: not run with commit=manual"
fi
if rtBoot 'stst.root=store=plain'; then
	assertEq '00001 ' "$(rtDeltas)" "hook: created file causes a delta"
fi
rtScript=
if rtBoot 'stst.root=store=plain,commit=manual'; then
	assertEq checkpoint "$(cat "$rtFake/etc/hooked" 2>/dev/null)" "hook: created file folded"
fi

# rsync only in the new state: the fold runs the one of the view with its
# libraries. The root file system of this boot has none.
if command -v ldd >/dev/null; then
	rtFresh
	rtRsync=$(command -v rsync)
	for rtFile in $rtRsync $(ldd "$rtRsync" | grep -o '/[^ :)]*' | sort -u); do
		# Directories like /lib may be links into /usr.
		rtDir=$(readlink -f "${rtFile%/*}")
		mkdir -p "$rtFake/pkg$rtDir" && cp -L "$rtFile" "$rtFake/pkg$rtDir/"
	done
	# glibc finds libraries outside the default directories with its cache.
	if [ -r /etc/ld.so.cache ]; then
		mkdir -p "$rtFake/pkg/etc" && cp /etc/ld.so.cache "$rtFake/pkg/etc/"
	fi
	# The paths below /usr and /lib are bind mounts of the host in the
	# test; write the files into the upper below them.
	# Without commit=: the default is shutdown.
	rtScript="echo new >/etc/new; cp -a /pkg/. /.stst-mnt/rw/upper/; $rtCheckpoint"
	if rtBoot 'stst.root=store=plain'; then
		assertEq '00001 ' "$(rtDeltas)" "rsync in the delta: delta written"
		unsquashfs -l "$rtFake/.stst-delta.00001" | grep -q '/etc/new$' ||
			testFail "rsync in the delta: delta incomplete"
	fi
	rtScript=
	export RB_NO_RSYNC=1
	rtBoot 'stst.root=store=plain,commit=manual'
	rtOk=$?
	unset RB_NO_RSYNC
	if [ $rtOk -eq 0 ]; then
		assertEq new "$(cat "$rtFake/etc/new" 2>/dev/null)" "rsync in the delta: folded"
		assertEq '' "$(rtDeltas)" "rsync in the delta: delta removed"
		assertEq 755 "$(stat -c %a "$rtFake/proc")" "rsync in the delta: /proc untouched"
		[ -x "$rtFake$(readlink -f "$rtRsync")" ] || testFail "rsync in the delta: rsync itself folded"
	fi
fi

testDone
