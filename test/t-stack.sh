# shellcheck shell=sh
# STST_* is evaluated by stackSetup.
# shellcheck disable=SC2034
#
# lib/stst/stack.sh: mount, repeated mount, commit with remount, busy
# stack, unmount with and without commit, signal files, degraded mode.
# Needs root, loop devices, squashfs and overlay.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs fuser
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

# Busy stack: the commit is refused.
echo C >"$STST_TARGET/file"
(cd "$STST_TARGET" && exec sleep 30) &
stPid=$!
sleep 1
assertStatus 1 "commit while busy" stQuiet stackCommit
assertEq 00003 "$(corePtrGet current)" "no generation while busy"
kill "$stPid"
wait "$stPid" 2>/dev/null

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
assertStatus 0 "explicit discard without overlay" stQuiet stackUmount nocommit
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
mkdir -p "$STST_HOOKDIR/preCommit/30-dir"
stHook() {
	printf '#!/bin/sh\n%s\n' "$2" >"$STST_HOOKDIR/preCommit/$1"
	chmod 0755 "$STST_HOOKDIR/preCommit/$1"
}
stHook 20-second 'echo "second $STST_HOOK $STST_NAME" >>"$STST_TARGET/hooked"'
stHook 10-first 'echo first >"$STST_TARGET/hooked"; rm -f "$STST_TARGET/junk"'
stHook 40-old.bak 'echo backup >>"$STST_TARGET/hooked"'
stHook 50-off 'echo off >>"$STST_TARGET/hooked"'
chmod 0644 "$STST_HOOKDIR/preCommit/50-off"

# The hooks also run with an empty upper; what they create is committed.
stQuiet stackMount
stGen=$(corePtrGet current)
assertStatus 0 "hooks: commit without changes" stQuiet stackCommit
[ "$stGen" != "$(corePtrGet current)" ] || testFail "hooks: no commit of a created file"
[ -e "$STST_TARGET/hooked" ] || testFail "hooks: not run without changes"
echo junk >"$STST_TARGET/junk"
assertStatus 0 "hooks: commit" stQuiet stackCommit
assertEq 'first
second preCommit t' "$(cat "$STST_TARGET/hooked")" "hooks: order, names, environment"
[ -e "$STST_TARGET/junk" ] && testFail "hooks: removed file committed"

# A failing hook prevents the commit; the changes stay in the upper.
stGen=$(corePtrGet current)
stHook 15-refuse 'exit 3'
echo kept >"$STST_TARGET/kept"
assertStatus 1 "hooks: commit refused" stQuiet stackCommit
assertEq "$stGen" "$(corePtrGet current)" "hooks: no new generation"
assertEq kept "$(cat "$STST_TARGET/kept")" "hooks: changes still there"
STST_COMMIT=shutdown
assertStatus 1 "hooks: unmount refused" stQuiet stackUmount
STST_COMMIT=manual
assertStatus 0 "hooks: unmount without commit" stQuiet stackUmount nocommit
# No commit, no hook.
stQuiet stackMount
assertStatus 0 "hooks: unmount with commit=manual" stQuiet stackUmount
STST_COMMIT=
STST_HOOKDIR=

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
