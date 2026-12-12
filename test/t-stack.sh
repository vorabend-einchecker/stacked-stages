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
assertEq "world=mount
source=$stBase/store
target=$stBase/target
options=name=t,store=squashfs
fstab=" "$(cat "$stBase/run/t/stack")" "runtime record"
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

echo E >"$STST_TARGET/file"
mkdir -p "$STST_RUN/t"
: >"$STST_RUN/t/nocommit"
stQuiet stackUmount
assertEq 00004 "$(corePtrGet current)" "nocommit below /run"
[ -e "$STST_RUN/t/nocommit" ] && testFail "volatile nocommit is not consumed"

STST_COMMIT=manual
stQuiet stackMount
echo F >"$STST_TARGET/file"
: >"$STST_SOURCE/commit-requested"
stQuiet stackUmount
assertEq 00005 "$(corePtrGet current)" "commit-requested"
[ -e "$STST_SOURCE/commit-requested" ] && testFail "commit-requested is left behind"

STST_COMMIT=shutdown
stQuiet stackMount
echo G >"$STST_TARGET/file"
: >"$STST_SOURCE/nocommit"
stQuiet stackUmount
assertEq 00005 "$(corePtrGet current)" "persistent nocommit"

# commit-requested takes precedence over both kinds of nocommit.
stQuiet stackMount
echo H >"$STST_TARGET/file"
mkdir -p "$STST_RUN/t"
: >"$STST_RUN/t/nocommit"
: >"$STST_SOURCE/commit-requested"
stQuiet stackUmount
assertEq 00006 "$(corePtrGet current)" "commit-requested over nocommit"
[ -e "$STST_SOURCE/commit-requested" ] && testFail "commit-requested is left behind"
rm -f "$STST_SOURCE/nocommit"
STST_COMMIT=manual

# --- degraded mode: the overlay fails ----------------------------------

STST_OVL_OPTS=doesnotexist
assertStatus 0 "onerror=ro: warning" stQuiet stackMount
[ -r "$stBase/run/t/stack" ] || testFail "no runtime record in degraded mode"
assertEq H "$(cat "$STST_TARGET/file")" "generation visible read-only"
if (echo X >"$STST_TARGET/file") 2>/dev/null; then
	testFail "degraded stack is writable"
fi
STST_ONERROR=fail
assertStatus 1 "onerror=fail: error" stQuiet stackMount
unset STST_OVL_OPTS STST_ONERROR
assertStatus 0 "repeated mount after the fix" stQuiet stackMount
assertEq "overlay stst:t@00006" "$(coreTopMount "$STST_TARGET")" "overlay after repeated mount"
stQuiet stackUmount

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
assertEq mount "$STST_WORLD" "world from record"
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
