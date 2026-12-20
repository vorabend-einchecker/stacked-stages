# shellcheck shell=sh
# STST_* is evaluated by stackSetup, which sets the stack* variables.
# shellcheck disable=SC2034,SC2154
#
# lib/stst/busy/proc.sh: who is found, who is not, and what a refusal leaves
# alone. Needs root, loop devices, squashfs and overlay.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs
testRequireRoot
testLoadCore

buBase=$(testTmpDir)
STST_RUN=$buBase/run
STST_HOOKDIR=$buBase/hooks
configParse "$buBase/store" "$buBase/target" "name=b,store=squashfs" ||
	testFail "configParse"
buTree=$(testTmpDir)
mkdir "$buTree/sub" "$buTree/a b"
echo A >"$buTree/file"

buQuiet() {
	"$@" >/dev/null 2>&1
}
# buStart <directory> <command>: a user of the stack, in buPid.
buStart() {
	(cd "$1" && shift && exec "$@") >/dev/null 2>&1 &
	buPid=$!
	sleep 1
}
buStop() {
	kill "$buPid"
	wait "$buPid" 2>/dev/null
}
# buFound <expected how> <description>: what the search says about buPid.
buFound() {
	assertEq "$1" "$(busyCall users "$stackTarget" "$stackLower" |
		sed -n "s/^$buPid //p" | tr '\n' ' ')" "$2"
}

# --- invalid values -------------------------------------------------------

for STST_BUSY in nosuch ../busy/proc; do
	assertStatus 1 "busy=$STST_BUSY" buQuiet stackSetup
done
STST_BUSY=none
assertStatus 0 "busy=none" buQuiet stackSetup
STST_BUSY=

# --- who is found ---------------------------------------------------------

# Once with the generation below the overlay, once elsewhere.
for STST_LOWER in '' "$buBase/lower"; do
	buCase=${STST_LOWER:+lower}
	STST_SOURCE=$buBase/store$buCase
	STST_TARGET=$buBase/target$buCase
	mkdir -p "$STST_SOURCE" "$STST_TARGET"
	stackSetup || testFail "stackSetup"
	buQuiet coreCommit "$buTree"
	buQuiet stackMount || testFail "mount"
	mount -t tmpfs busub "$STST_TARGET/a b" || testFail "mount below"

	assertEq '' "$(busyCall users "$stackTarget" "$stackLower")" "nobody"

	buStart "$STST_TARGET/sub" sleep 30
	buFound 'cwd ' "working directory"
	# The refusal names the user and leaves the mount below alone.
	echo new >"$STST_TARGET/new"
	for buOp in stackCommit stackDiscard stackUmount; do
		buOut=$($buOp 2>&1) && testFail "$buOp: not refused"
		case $buOut in
		*"process $buPid (sleep): cwd"*) ;;
		*) testFail "$buOp: user not named: $buOut" ;;
		esac
		assertEq "tmpfs busub" "$(coreTopMount "$STST_TARGET/a\\040b")" "$buOp: mount below"
	done
	assertEq new "$(cat "$STST_TARGET/new")" "changes kept"
	buStop

	buStart "$STST_TARGET/a b" sleep 30
	buFound 'cwd ' "mount below"
	buStop

	buStart / sh -c "exec sleep 30 <'$STST_TARGET/file'"
	buFound 'file ' "open file"
	buStop

	mkdir "$STST_TARGET/gone"
	buStart "$STST_TARGET/gone" sleep 30
	rmdir "$STST_TARGET/gone"
	buFound 'cwd ' "deleted working directory"
	buStop

	# Under its own name: it may be busybox.
	cp /bin/sleep "$STST_TARGET/sub/sleep"
	buStart / "$STST_TARGET/sub/sleep" 30
	buFound 'mapped ' "running program"
	buStop
	rm "$STST_TARGET/sub/sleep"

	# The same path, but another mount: not a user.
	if unshare -m true 2>/dev/null; then
		buStart "$STST_TARGET/sub" unshare -m sleep 30
		buFound '' "other mount namespace"
		buStop
	fi
	umount "$STST_TARGET/a b"
	if [ -n "$buCase" ]; then
		buStart "$STST_LOWER" sleep 30
		buFound 'cwd ' "generation in use"
		buGen=$(corePtrGet current)
		assertStatus 1 "generation in use: commit" buQuiet stackCommit
		assertEq "$buGen" "$(corePtrGet current)" "generation in use: no new one"
		buStop
	fi

	# Called from within the stack, stst itself is the user.
	(cd "$STST_TARGET/sub" && buQuiet stackCommit) && testFail "from within: not refused"

	# The search misses a loop device, umount does not.
	cp "$STST_SOURCE/gen/$(corePtrGet current).sqfs" "$STST_TARGET/img"
	mkdir -p "$buBase/img"
	if mount -t squashfs -o ro,loop "$STST_TARGET/img" "$buBase/img"; then
		assertEq '' "$(busyCall users "$stackTarget" "$stackLower")" "loop device"
		assertStatus 1 "loop device: commit" buQuiet stackCommit
		assertEq new "$(cat "$STST_TARGET/new")" "loop device: changes kept"
		umount "$buBase/img"
	fi
	rm "$STST_TARGET/img"

	# A search that fails is only a warning.
	(
		# shellcheck disable=SC2317,SC2329
		busy_proc_users() { return 1; }
		buQuiet stackCommit
	) || testFail "failed search: commit"
	assertEq 00002 "$(corePtrGet current)" "failed search: new generation"
	assertStatus 0 "unmount" buQuiet stackUmount
done

testDone
