# shellcheck shell=sh
# STST_* is evaluated by stackSetup.
# shellcheck disable=SC2034
#
# lib/stst/stack.sh: mount, repeated mount, commit with remount, busy
# stack, unmount with and without commit, signal files, degraded mode.
# Needs root, loop devices, squashfs and overlay.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs
testRequireRoot
testLoadCore

stBase=$(testTmpDir)
STST_RUN=$stBase/run
configParse "$stBase/store" "$stBase/target" "name=t,store=squashfs" ||
	testFail "configParse"
mkdir -p "$STST_SOURCE" "$STST_TARGET"

stackSetup || testFail "stackSetup"

# First generation from a directory (what "stst init" does).
stInit=$(testTmpDir)
echo A >"$stInit/file"
coreCommit "$stInit" >/dev/null 2>&1 || testFail "first generation"

# stCount <type>: number of mounts of this type at the target.
stCount() {
	coreMountsAt "$STST_TARGET" | grep -c "^$1 "
}

stQuiet() {
	"$@" >/dev/null 2>&1
}

# --- mount and repeated mount ------------------------------------------

assertStatus 0 "mount" stQuiet stackMount
assertEq A "$(cat "$STST_TARGET/file")" "content after mount"
assertEq "overlay stst:t@00001" "$(coreTopMount "$STST_TARGET")" "overlay source"
assertEq "managed-by=mount
defined-by=mount options
source=$stBase/store
store=$stBase/store
target=$stBase/target
options=name=t,store=squashfs
fstab=" "$(cat "$stBase/run/t/stack")" "runtime record"
# The upper tmpfs gets the default options (upper.opts=mode=0755).
case $(grep " $stBase/run/t/rw " /proc/mounts) in
*mode=755*) ;;
*) testFail "upper tmpfs without the default mode: $(grep " $stBase/run/t/rw " /proc/mounts)" ;;
esac
assertStatus 0 "repeated mount" stQuiet stackMount
assertEq 1 "$(stCount squashfs)" "one generation after repeated mount"
assertEq 1 "$(stCount overlay)" "one overlay after repeated mount"

stOut=$(stackMount 2>&1)
case $stOut in
*'Generation 00001 (read-only)'*'[ ok ]'*) ;;
*) testFail "step message missing: $stOut" ;;
esac

# --- commit while running ----------------------------------------------

echo B >"$STST_TARGET/file"
assertStatus 0 "commit" stQuiet stackCommit
assertEq "overlay stst:t@00002" "$(coreTopMount "$STST_TARGET")" "remounted on generation 2"
assertEq B "$(cat "$STST_TARGET/file")" "content after commit"
assertStatus 0 "upper empty after commit" upperCall isEmpty
assertEq 00002 "$(storeCall genList)" "old generation discarded"

assertStatus 0 "commit without changes" stQuiet stackCommit
assertEq 00002 "$(corePtrGet current)" "no new generation without changes"
assertStatus 0 "forced commit" stQuiet stackCommit force
assertEq 00003 "$(corePtrGet current)" "commit force"

# Busy stack: the commit is refused, by the search in /proc as well as by
# umount alone (busy=none).
echo C >"$STST_TARGET/file"
(cd "$STST_TARGET" && exec sleep 30) &
stPid=$!
sleep 1
for busyPlugin in none proc; do
	assertStatus 1 "commit while busy ($busyPlugin)" stQuiet stackCommit
done
assertEq 00003 "$(corePtrGet current)" "no generation while busy"
assertEq C "$(cat "$STST_TARGET/file")" "changes kept while busy"
[ -e "$stBase/run/t/view" ] && testFail "view left after a refused commit"
kill "$stPid"
wait "$stPid" 2>/dev/null

# An open file, from the generation and from the upper (fuser -m misses them
# on OverlayFS), and a running program.
echo D >"$STST_TARGET/open"
cp /bin/sleep "$STST_TARGET/prog"
for stF in file open; do
	exec 9<"$STST_TARGET/$stF"
	for busyPlugin in none proc; do
		assertStatus 1 "commit with open file ($stF, $busyPlugin)" stQuiet stackCommit
	done
	exec 9<&-
done
if "$STST_TARGET/prog" 0 2>/dev/null; then
	"$STST_TARGET/prog" 30 &
	stPid=$!
	sleep 1
	for busyPlugin in none proc; do
		assertStatus 1 "commit with running program ($busyPlugin)" stQuiet stackCommit
	done
	kill "$stPid"
	wait "$stPid" 2>/dev/null
fi
assertEq 00003 "$(corePtrGet current)" "no generation while in use"
rm "$STST_TARGET/open" "$STST_TARGET/prog"

# --- unmount and signal files ------------------------------------------

STST_COMMIT=manual
assertStatus 0 "unmount without commit" stQuiet stackUmount
assertEq 0 "$(coreMountsAt "$STST_TARGET" | wc -l | tr -d ' ')" "nothing mounted any more"
[ -e "$stBase/run/t/stack" ] && testFail "runtime record left after unmount"
assertEq 00003 "$(corePtrGet current)" "commit=manual does not commit"
stQuiet stackMount
assertEq B "$(cat "$STST_TARGET/file")" "change discarded"

STST_COMMIT=shutdown
echo D >"$STST_TARGET/file"
assertStatus 0 "unmount with commit" stQuiet stackUmount
assertEq 00004 "$(corePtrGet current)" "commit=shutdown"
stQuiet stackMount
assertEq D "$(cat "$STST_TARGET/file")" "content after shutdown commit"

# --- signal files in the root of the stack -----------------------------

# stGenAfter <expected increment> <description>: compare current with
# stGenBase and remember the new value.
stGenBase=$(corePtrGet current)
stGenAfter() {
	stGenNow=$(corePtrGet current)
	assertEq "$(($(coreGenNum "$stGenBase") + $1))" "$(coreGenNum "$stGenNow")" "$2"
	stGenBase=$stGenNow
}

# .stst-nocommit-once suppresses commit=shutdown once.
echo E >"$STST_TARGET/file"
: >"$STST_TARGET/.stst-nocommit-once"
stQuiet stackUmount
stGenAfter 0 "nocommit-once"
stQuiet stackMount
[ -e "$STST_TARGET/.stst-nocommit-once" ] && testFail "nocommit-once survives"

# .stst-commit-once commits with commit=manual and is not committed.
STST_COMMIT=manual
echo F >"$STST_TARGET/file"
: >"$STST_TARGET/.stst-commit-once"
stQuiet stackUmount
stGenAfter 1 "commit-once"
stQuiet stackMount
assertEq F "$(cat "$STST_TARGET/file")" "content after commit-once"
[ -e "$STST_TARGET/.stst-commit-once" ] && testFail "commit-once is part of the generation"

# Without other changes, a commit signal does not create a generation.
: >"$STST_TARGET/.stst-commit-once"
stQuiet stackUmount
stGenAfter 0 "commit-once without changes"
stQuiet stackMount

# A manual commit never takes a -once file into the generation.
: >"$STST_TARGET/.stst-commit-once"
echo F2 >"$STST_TARGET/file"
stQuiet stackCommit
stGenAfter 1 "manual commit with commit-once present"
[ -e "$STST_TARGET/.stst-commit-once" ] && testFail "manual commit keeps commit-once"

# .stst-commit-always is part of the generation and commits every time.
: >"$STST_TARGET/.stst-commit-always"
echo G >"$STST_TARGET/file"
stQuiet stackUmount
stGenAfter 1 "commit-always, first"
stQuiet stackMount
[ -e "$STST_TARGET/.stst-commit-always" ] || testFail "commit-always is not part of the generation"
echo G2 >"$STST_TARGET/file"
stQuiet stackUmount
stGenAfter 1 "commit-always, second"
stQuiet stackMount

# A commit request wins over a no-commit request.
: >"$STST_TARGET/.stst-nocommit-always"
echo H >"$STST_TARGET/file"
stQuiet stackUmount
stGenAfter 1 "commit wins over nocommit"
stQuiet stackMount

# .stst-nocommit-always, committed by hand, suppresses commit=shutdown.
rm -f "$STST_TARGET/.stst-commit-always"
stQuiet stackCommit
stGenAfter 1 "manual commit of nocommit-always"
STST_COMMIT=shutdown
echo I >"$STST_TARGET/file"
stQuiet stackUmount
stGenAfter 0 "nocommit-always"
stQuiet stackMount
rm -f "$STST_TARGET/.stst-nocommit-always"
STST_COMMIT=manual
stQuiet stackCommit
stGenAfter 1 "nocommit-always removed"

# Only signal files of signal.owner count (default root).
echo J >"$STST_TARGET/file"
: >"$STST_TARGET/.stst-commit-once"
chown 65534 "$STST_TARGET/.stst-commit-once"
stOut=$(stackUmount 2>&1)
stGenAfter 0 "signal of another owner is ignored"
case $stOut in
*'not owned by root'*) ;;
*) testFail "foreign signal file not reported: $stOut" ;;
esac
stQuiet stackMount
echo J >"$STST_TARGET/file"
: >"$STST_TARGET/.stst-commit-once"
chown 65534 "$STST_TARGET/.stst-commit-once"
STST_SIGNAL_OWNER=any
stQuiet stackUmount
stGenAfter 1 "signal.owner=any"
unset STST_SIGNAL_OWNER

# --- messages and idempotent unmount -----------------------------------

stQuiet stackMount
stOut=$(stackUmount 2>&1)
case $stOut in
*'Unmounting overlay at'*'Discarding upper'*'Unmounting generation'*) ;;
*) testFail "unmount messages: $stOut" ;;
esac

# A plain umount removes only the overlay; stackUmount finishes the job.
stQuiet stackMount
umount "$STST_TARGET"
assertStatus 0 "finish a partly unmounted stack" stQuiet stackUmount
assertEq 0 "$(coreMountsAt "$STST_TARGET" | wc -l | tr -d ' ')" "nothing left mounted"

# With changes in the upper and no overlay, unmounting is refused ...
stQuiet stackMount
echo K >"$STST_TARGET/file"
umount "$STST_TARGET"
assertStatus 1 "refuse to discard changes without overlay" stQuiet stackUmount
assertEq squashfs "$(coreTopMount "$STST_TARGET" | cut -d' ' -f1)" "generation stays mounted"
# ... mounting again restores the overlay on the existing upper ...
stQuiet stackMount
assertEq K "$(cat "$STST_TARGET/file")" "changes back after mounting again"
umount "$STST_TARGET"
# ... and an explicit discard is allowed.
assertStatus 0 "explicit discard without overlay" stQuiet stackDown discard
assertEq 0 "$(coreMountsAt "$STST_TARGET" | wc -l | tr -d ' ')" "nothing left after discard"
stGenAfter 0 "no generation from the refused unmount"

stQuiet stackMount
stExpect=$(cat "$STST_TARGET/file")
stQuiet stackUmount

# --- degraded mode: the overlay fails ----------------------------------

STST_OVL_OPTS=doesnotexist
assertStatus 0 "onerror=ro: warning" stQuiet stackMount
[ -r "$stBase/run/t/stack" ] || testFail "no runtime record in degraded mode"
assertEq "$stExpect" "$(cat "$STST_TARGET/file")" "generation visible read-only"
if (echo X >"$STST_TARGET/file") 2>/dev/null; then
	testFail "degraded stack is writable"
fi
STST_ONERROR=fail
assertStatus 1 "onerror=fail: error" stQuiet stackMount
unset STST_OVL_OPTS STST_ONERROR
assertStatus 0 "repeated mount after the fix" stQuiet stackMount
assertEq "overlay stst:t@$(corePtrGet current)" "$(coreTopMount "$STST_TARGET")" "overlay after repeated mount"
stQuiet stackUmount

# --- hooks -------------------------------------------------------------

STST_HOOKDIR=$stBase/hooks
stLog=$stBase/hooklog
export stLog
# stHook <hook/file> <content>
stHook() {
	mkdir -p "$STST_HOOKDIR/${1%/*}"
	printf '#!/bin/sh\n%s\n' "$2" >"$STST_HOOKDIR/$1"
	chmod 0755 "$STST_HOOKDIR/$1"
}
# stHookLog <expected> <description>: the hooks since the last call.
stHookLog() {
	assertEq "$1" "$(cat "$stLog" 2>/dev/null)" "$2"
	rm -f "$stLog"
}
# stIn <directory> <command>: run it while this directory is in use.
stIn() {
	cd "$1" && shift && "$@" >/dev/null 2>&1
}
# Every hook logs what it sees and fails, which must not change anything.
for stH in preMount postMount onMountFail onDegraded preUmount preDiscard \
	preCommit postCommit postUmount; do
	stHook $stH/20-log 'm=-; [ ! -e "$STST_TARGET/file" ] || m=mounted
f=${STST_GEN_FILE##*/}
echo "$STST_HOOK $STST_ACTION $STST_NAME gen=${STST_GEN#0000} file=${f#0000} old=${STST_GEN_OLD#0000} result=$STST_RESULT discarded=$STST_DISCARDED $m" >>"$stLog"
exit 3'
done
STST_SOURCE=$stBase/hookstore
STST_TARGET=$stBase/hooktarget
mkdir -p "$STST_TARGET"
STST_COMMIT=manual
stackSetup
stQuiet coreCommit "$stInit"

assertStatus 0 "hooks: mount" stQuiet stackMount
stHookLog 'preMount mount t gen=1 file=1.sqfs old= result= discarded= -
postMount mount t gen=1 file=1.sqfs old= result= discarded= mounted' "hooks: mount"
assertStatus 0 "hooks: repeated mount" stQuiet stackMount
stHookLog '' "hooks: repeated mount"

echo x >"$STST_TARGET/x"
assertStatus 0 "hooks: commit" stQuiet stackCommit
stHookLog 'preUmount commit t gen=1 file=1.sqfs old=1 result=none discarded=no mounted
preCommit commit t gen=1 file=1.sqfs old=1 result=none discarded=no mounted
postCommit commit t gen=2 file=2.sqfs old=1 result=new discarded=no mounted
postUmount commit t gen=2 file=2.sqfs old=1 result=new discarded=no -
preMount commit t gen=2 file=2.sqfs old=1 result=new discarded=no -
postMount commit t gen=2 file=2.sqfs old=1 result=new discarded=no mounted' "hooks: commit"

assertStatus 0 "hooks: commit without changes" stQuiet stackCommit
stHookLog 'preUmount commit t gen=2 file=2.sqfs old=2 result=none discarded=no mounted
postCommit commit t gen=2 file=2.sqfs old=2 result=unchanged discarded=no mounted
postUmount commit t gen=2 file=2.sqfs old=2 result=unchanged discarded=no -
preMount commit t gen=2 file=2.sqfs old=2 result=unchanged discarded=no -
postMount commit t gen=2 file=2.sqfs old=2 result=unchanged discarded=no mounted' "hooks: commit without changes"

echo y >"$STST_TARGET/y"
assertStatus 0 "hooks: discard" stQuiet stackDiscard
stHookLog 'preUmount discard t gen=2 file=2.sqfs old=2 result=none discarded=no mounted
preDiscard discard t gen=2 file=2.sqfs old=2 result=none discarded=no mounted
postUmount discard t gen=2 file=2.sqfs old=2 result=none discarded=yes -
preMount discard t gen=2 file=2.sqfs old=2 result=none discarded=yes -
postMount discard t gen=2 file=2.sqfs old=2 result=none discarded=yes mounted' "hooks: discard"
[ -e "$STST_TARGET/y" ] && testFail "hooks: discard: change kept"

# commit=manual: changes are discarded; the -once files are no changes.
echo y >"$STST_TARGET/y"
assertStatus 0 "hooks: unmount with changes" stQuiet stackUmount
assertEq 'preUmount preDiscard postUmount ' "$(cut -d' ' -f1 "$stLog" | tr '\n' ' ')" "hooks: unmount with changes"
assertStatus 0 "hooks: repeated unmount" stQuiet stackUmount
rm -f "$stLog"
stQuiet stackMount
touch "$STST_TARGET/.stst-nocommit-once"
rm -f "$stLog"
assertStatus 0 "hooks: unmount without changes" stQuiet stackUmount
assertEq 'preUmount postUmount ' "$(cut -d' ' -f1 "$stLog" | tr '\n' ' ')" "hooks: unmount without changes"
rm -f "$stLog"

# In use: refused before preCommit and preDiscard, stays mounted with its
# changes. With busy=none, umount refuses later.
stQuiet stackMount
echo z >"$STST_TARGET/z"
rm -f "$stLog"
assertStatus 1 "hooks: commit while in use" stIn "$STST_TARGET" stackCommit
stHookLog 'preUmount commit t gen=2 file=2.sqfs old=2 result=none discarded=no mounted' "hooks: in use"
assertStatus 1 "hooks: discard while in use" stIn "$STST_TARGET" stackDiscard
stHookLog 'preUmount discard t gen=2 file=2.sqfs old=2 result=none discarded=no mounted' "hooks: discard in use"
busyPlugin=none
assertStatus 1 "hooks: commit while in use, busy=none" stIn "$STST_TARGET" stackCommit
busyPlugin=proc
stHookLog 'preUmount commit t gen=2 file=2.sqfs old=2 result=none discarded=no mounted
preCommit commit t gen=2 file=2.sqfs old=2 result=none discarded=no mounted' "hooks: in use, busy=none"
# preUmount stops the user: the search comes afterwards.
stHook preUmount/30-stop 'kill "$(cat "$stLog.pid")"; sleep 1'
(cd "$STST_TARGET" && exec sleep 30) &
echo $! >"$stLog.pid"
(
	# shellcheck disable=SC2317,SC2329
	stackCommitSteps() { return 7; }
	# shellcheck disable=SC2317,SC2329
	stackUsers() { echo searched >>"$stLog"; }
	stQuiet stackCommit
)
wait "$(cat "$stLog.pid")" 2>/dev/null
assertEq 'preUmount searched ' "$(cut -d' ' -f1 "$stLog" | tr '\n' ' ')" "hooks: search after preUmount"
rm -f "$stLog" "$STST_HOOKDIR/preUmount/30-stop"
assertEq z "$(cat "$STST_TARGET/z")" "hooks: in use: changes kept"

# A failed build is reported to postCommit; the stack stays mounted.
(
	# shellcheck disable=SC2317,SC2329
	coreCommit() { return 1; }
	stQuiet stackCommit
) && testFail "hooks: failed commit: exit code"
assertEq 'preUmount:none preCommit:none postCommit:failed ' \
	"$(sed 's/ .*result=\([a-z]*\) .*/:\1/' "$stLog" | tr '\n' ' ')" "hooks: failed commit"
assertEq z "$(cat "$STST_TARGET/z")" "hooks: failed commit: changes kept"
rm -f "$stLog"

# postCommit sees the stack at STST_VIEW, read-only; nobody else has it.
rm -rf "$STST_HOOKDIR"
for stH in preUmount preCommit postUmount postMount; do
	stHook $stH/1 'echo "$STST_HOOK view=$STST_VIEW" >>"$stLog"'
done
stHook postCommit/1 'echo "z=$(cat "$STST_VIEW/z")" >>"$stLog"
echo x 2>/dev/null >"$STST_VIEW/z" && echo written >>"$stLog"
[ -e "$STST_TARGET/z" ] && echo "still at the target" >>"$stLog"
echo "$STST_VIEW" >>"$stLog"'
for stWant in failed new; do
	(
		# shellcheck disable=SC2317,SC2329
		[ $stWant = new ] || coreCommit() { return 1; }
		stQuiet stackCommit
	)
	stRest=
	[ $stWant = failed ] || stRest='
postUmount view=
postMount view='
	stHookLog "preUmount view=
preCommit view=
z=z
$stBase/run/t/view$stRest" "view: $stWant"
	[ -e "$stBase/run/t/view" ] && testFail "view: $stWant: left over"
	echo rw >"$STST_TARGET/rw" || testFail "view: $stWant: target not writable"
	assertEq z "$(cat "$STST_TARGET/z")" "view: $stWant: content"
done

# A process of a hook stays in the view: detached, the commit is fine.
stHook postCommit/1 '(cd "$STST_VIEW" && exec sleep 5) >/dev/null 2>&1 &
sleep 1'
echo busyview >"$STST_TARGET/rw"
stGen=$(corePtrGet current)
assertStatus 0 "view: in use by a hook" stQuiet stackCommit
[ "$stGen" != "$(corePtrGet current)" ] || testFail "view: in use by a hook: no generation"
assertEq busyview "$(cat "$STST_TARGET/rw")" "view: in use by a hook: content"
assertEq '' "$(coreMountsAt "$stBase/run/t/view")" "view: in use by a hook: still mounted"
rm -f "$stLog"
rm -rf "$STST_HOOKDIR"

# A commit killed while it builds leaves the view. The next operation puts
# the stack back, unless that commit is still running.
for stNext in stackMount stackCommit stackUmount; do
	echo "$stNext" >"$STST_TARGET/rw"
	(
		STST_FAULT=genBuild
		stQuiet stackCommit
	)
	assertEq overlay "$(coreTopMount "$stBase/run/t/view" | cut -d' ' -f1)" "interrupted, $stNext: view"
	sleep 30 &
	stPid=$!
	echo "$stPid" >"$stBase/run/t/view.pid"
	assertStatus 1 "commit running, $stNext" stQuiet $stNext
	kill "$stPid"
	wait "$stPid" 2>/dev/null
	# A zombie does not count: nobody waits for the first sleep.
	sh -c 'sleep 0 & echo $! >"$1"; exec sleep 30' sh "$stBase/run/t/view.pid" &
	stPid=$!
	sleep 1
	[ $stNext != stackUmount ] || STST_COMMIT=shutdown
	assertStatus 0 "interrupted, $stNext" stQuiet $stNext
	[ $stNext != stackUmount ] || stQuiet stackMount
	assertEq "$stNext" "$(cat "$STST_TARGET/rw")" "interrupted, $stNext: changes"
	assertEq '' "$(coreMountsAt "$stBase/run/t/view")" "interrupted, $stNext: view gone"
	kill "$stPid"
	wait "$stPid" 2>/dev/null
done
STST_COMMIT=manual
echo z >"$STST_TARGET/z"

# preCommit changes the view; order, names and modes of the files.
rm -rf "$STST_HOOKDIR"
stHook preCommit/20-second 'echo second >>"$STST_TARGET/hooked"'
stHook preCommit/10-first 'echo first >"$STST_TARGET/hooked"; rm "$STST_TARGET/z"'
stHook preCommit/40-old.bak 'echo backup >>"$STST_TARGET/hooked"'
stHook preCommit/50-off 'echo off >>"$STST_TARGET/hooked"'
chmod 0644 "$STST_HOOKDIR/preCommit/50-off"
mkdir "$STST_HOOKDIR/preCommit/30-dir"
assertStatus 0 "hooks: preCommit" stQuiet stackCommit
assertEq 'first
second' "$(cat "$STST_TARGET/hooked")" "hooks: order and names"
[ -e "$STST_TARGET/z" ] && testFail "hooks: removed file committed"
stQuiet stackUmount

# preMount provides the store; without it, onMountFail.
rm -rf "$STST_HOOKDIR"
stHook onMountFail/1 'echo "$STST_HOOK gen=$STST_GEN" >>"$stLog"'
stHook onDegraded/1 'echo "$STST_HOOK" >>"$stLog"'
stHook postMount/1 'echo "$STST_HOOK" >>"$stLog"'
mv "$STST_SOURCE" "$STST_SOURCE.away"
assertStatus 1 "hooks: no store" stQuiet stackMount
stHookLog 'onMountFail gen=' "hooks: no store"
stHook preMount/1 'mv "$STST_SOURCE.away" "$STST_SOURCE"'
assertStatus 0 "hooks: store from preMount" stQuiet stackMount
stHookLog 'postMount' "hooks: store from preMount"
stQuiet stackUmount
rm -rf "$STST_HOOKDIR/preMount"
(
	# shellcheck disable=SC2317,SC2329
	upper_tmpfs_mount() { return 1; }
	# shellcheck disable=SC2317,SC2329
	pluginLoad() { :; }
	stQuiet stackMount
)
stHookLog 'onDegraded' "hooks: degraded"
stQuiet stackUmount

# --- other file systems below the stack --------------------------------

rm -rf "$STST_HOOKDIR"
stTree=$(testTmpDir)
mkdir "$stTree/sub" "$stTree/a b"
echo A >"$stTree/file"
echo hidden >"$stTree/sub/hidden"
stExt=$(testTmpDir)
echo external >"$stExt/external"
STST_SOURCE=$stBase/belowstore
stackSetup
stQuiet coreCommit "$stTree"

# stBelow: mounts below the stack, nested and with a space.
stBelow() {
	mount --bind "$stExt" "$STST_TARGET/sub" &&
		mount -t tmpfs stsub "$STST_TARGET/a b" &&
		mkdir "$STST_TARGET/a b/deep" &&
		mount -t tmpfs stdeep "$STST_TARGET/a b/deep"
}
stFiles() {
	unsquashfs -l "$STST_SOURCE/gen/$(corePtrGet current).sqfs" | sed -n 's|^squashfs-root/||p' | tr '\n' ','
}
stQuiet stackMount
stBelow || testFail "below: mounts"
echo new >"$STST_TARGET/new"
assertStatus 0 "commit.fs=one" stQuiet stackCommit
assertEq 'a b,file,new,sub,sub/hidden,' "$(stFiles)" "commit.fs=one"
assertEq hidden "$(cat "$STST_TARGET/sub/hidden")" "commit.fs=one: mounted again without the others"

stBelow
echo new2 >"$STST_TARGET/new"
STST_COMMIT_FS=cross
assertStatus 0 "commit.fs=cross" stQuiet stackCommit
assertEq 'a b,a b/deep,file,new,sub,sub/external,' "$(stFiles)" "commit.fs=cross"
STST_COMMIT_FS=
[ -e "$stExt/external" ] || testFail "commit.fs=cross: content of the other file system gone"

# One of them in use: nothing is committed.
echo new3 >"$STST_TARGET/new"
stGen=$(corePtrGet current)
for STST_COMMIT_FS in one cross; do
	mount -t tmpfs stsub "$STST_TARGET/sub"
	echo open >"$STST_TARGET/sub/open"
	exec 9<"$STST_TARGET/sub/open"
	assertStatus 1 "below: in use ($STST_COMMIT_FS)" stQuiet stackCommit
	exec 9<&-
	assertEq "$stGen" "$(corePtrGet current)" "below: in use ($STST_COMMIT_FS): no new generation"
	assertEq new3 "$(cat "$STST_TARGET/new")" "below: in use ($STST_COMMIT_FS): changes kept"
	umount "$STST_TARGET/sub"
done
STST_COMMIT_FS=

assertStatus 0 "below: discard" stQuiet stackDiscard
assertEq new2 "$(cat "$STST_TARGET/new")" "below: discard"

# Another stack below: refused, with the command to run.
stOut=$(
	configParse "$stBase/innerstore" "$STST_TARGET/sub" "name=inner,store=squashfs"
	mkdir -p "$STST_SOURCE"
	stackSetup
	stQuiet coreCommit "$stInit"
	stQuiet stackMount || echo "inner mount failed"
)
assertEq '' "$stOut" "inner stack"
stOut=$(stackDiscard 2>&1) && testFail "inner stack: not refused"
case $stOut in
*"umount.stst $STST_TARGET/sub"*) ;;
*) testFail "inner stack: message: $stOut" ;;
esac
(
	stackRecordRead "$(stackRecordFile inner)" && stackSetup && stQuiet stackUmount
) || testFail "inner stack: unmount"

# 50-fstab: only after commit and discard, only below the stack.
mkdir -p "$STST_HOOKDIR/postMount"
cp "$TEST_TOPDIR/hooks/postMount/50-fstab" "$STST_HOOKDIR/postMount/"
cat >"$stBase/fstab" <<EOT
# comment
stfs1 $STST_TARGET/sub tmpfs defaults 0 0
stfs2 $STST_TARGET/a\\040b tmpfs mode=0700 0 0
stfs3 $STST_TARGET/a\\040b/deep tmpfs noauto 0 0
stfs4 $stBase/elsewhere tmpfs defaults 0 0
EOT
# busybox 1.31 does not find mount points with a space in fstab.
stSpace="$STST_TARGET/a\\040b "
if mount --version 2>&1 | grep -q util-linux; then
	:
else
	sed -i '/^stfs2/d' "$stBase/fstab"
	stSpace=
fi
mkdir -p "$stBase/elsewhere"
stHadFstab=1
[ -e /etc/fstab ] || { stHadFstab= && : >/etc/fstab; }
if mount --bind "$stBase/fstab" /etc/fstab; then
	assertStatus 0 "50-fstab: discard" stQuiet stackDiscard
	assertEq "$STST_TARGET/sub $stSpace" \
		"$(sed -n 's/^stfs[0-9] \([^ ]*\) .*/\1/p' /proc/mounts | tr '\n' ' ')" "50-fstab: mounted"
	stQuiet stackUmount
	stQuiet stackMount
	assertEq '' "$(grep '^stfs' /proc/mounts)" "50-fstab: not with mount"
	umount /etc/fstab
fi
[ -n "$stHadFstab" ] || rm -f /etc/fstab
stQuiet stackUmount

# Shared mounts (systemd): the umounts at the target must not reach the view.
stShared=$(testTmpDir)
mkdir -p "$stShared/tree/sub" "$stShared/ext"
echo external >"$stShared/ext/external"
cat >"$stShared/script" <<'EOT'
STST_FUNCTIONS=none
. "$STST_LIBDIR/core.sh"
. "$STST_LIBDIR/config.sh"
. "$STST_LIBDIR/stack.sh"
coreMsgInit
STST_RUN=$1/run
configParse "$1/store" "$1/tree" "name=shared,store=squashfs,commit.fs=cross,hookdir=/nonexistent"
stackSetup && stackInit && stackMount && mount --bind "$1/ext" "$1/tree/sub" &&
	stackCommit force && unsquashfs -l "$1/store/gen/00002.sqfs" | grep -q sub/external &&
	stackUmount
EOT
if unshare -m --propagation shared true 2>/dev/null; then
	export STST_LIBDIR
	# shellcheck disable=SC2086
	assertStatus 0 "shared mounts: commit" \
		unshare -m --propagation shared $STST_SHELL "$stShared/script" "$stShared"
fi

# stst init with the same choice.
mount --bind "$stExt" "$stTree/sub"
for stFs in one cross; do
	STST_SOURCE=$stBase/init-$stFs
	STST_TARGET=$stTree
	STST_COMMIT_FS=$stFs
	stackSetup
	assertStatus 0 "init, commit.fs=$stFs" stQuiet stackInit
	case $stFs in
	one) stWant='a b,file,sub,sub/hidden,' ;;
	cross) stWant='a b,file,sub,sub/external,' ;;
	esac
	assertEq "$stWant" "$(stFiles)" "init, commit.fs=$stFs"
done
umount "$stTree/sub"
STST_COMMIT_FS=both
assertStatus 1 "invalid commit.fs" stQuiet stackSetup

STST_COMMIT_FS=
STST_COMMIT=
STST_HOOKDIR=
STST_SOURCE=$stBase/store
STST_TARGET=$stBase/target
stackSetup

# --- upper none --------------------------------------------------------

STST_UPPER=none
stackSetup
assertStatus 0 "mount without upper" stQuiet stackMount
assertEq squashfs "$(coreTopMount "$STST_TARGET" | cut -d' ' -f1)" "generation only"
assertStatus 0 "unmount without upper" stQuiet stackUmount
STST_UPPER=tmpfs
stackSetup

# --- runtime record round trip and stack lookup ------------------------

stQuiet stackMount
assertEq "$STST_TARGET" "$(stackFindMounted t)" "stackFindMounted"
assertEq t "$(stackMountedNames | grep -x t)" "stackMountedNames"
STST_KEEP=9
stackRecordRead "$stBase/run/t/stack" || testFail "stackRecordRead"
assertEq "" "$STST_KEEP" "record replaces the definition"
assertEq "name=t,store=squashfs" "$STST_OPTIONS" "options from record"
assertEq mount "$STST_MANAGED_BY" "managed-by from record"
stQuiet stackUmount

# --- error cases -------------------------------------------------------

mv "$STST_SOURCE/current" "$STST_SOURCE/current.away"
assertStatus 1 "mount without current" stQuiet stackMount
assertEq 0 "$(coreMountsAt "$STST_TARGET" | wc -l | tr -d ' ')" "nothing mounted without current"
mv "$STST_SOURCE/current.away" "$STST_SOURCE/current"

STST_SOURCE=$STST_TARGET/store
assertStatus 1 "store inside the stack" stQuiet stackSetup
STST_SOURCE=$stBase/store
STST_TARGET=relative
assertStatus 1 "relative path" stQuiet stackSetup

testDone
