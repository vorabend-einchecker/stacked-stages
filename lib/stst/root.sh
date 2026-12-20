# shellcheck shell=sh
# The STST_* variables are read by stackSetup and the record; the plugin
# variables are set by stackSetup.
# shellcheck disable=SC2034,SC2154
#
# stst - root stack (stst-init)
#
# stst-init runs as PID 1 after the root file system is mounted, with or
# without an initramfs (init=/sbin/stst-init). It checks the root file system (fsck.sh), folds
# pending deltas into it, assembles the root stack, takes the existing
# mounts into it, switches to it with pivot_root and starts the original
# init (doc/design.rst, "Root-Stapel und Bootkette", "Commit des
# Root-Stapels"). This stage supports store=plain with upper=tmpfs.
#
# The commit of the root stack is split: the service stst-checkpoint
# saves the upper as delta /.stst-delta.<seq> at shutdown (rootCheckpoint),
# the next boot folds it in place (rootFold).
#
# Every step is reported on the console and in /dev/kmsg. If a step fails
# before the switch, everything is rolled back, the root file system gets
# its original ro/rw state back, and stst.onerror decides: init (default,
# boot the original root), shell or panic.
#
# Test hooks (never needed on a real system):
#   STST_CMDLINE_FILE    file with the kernel command line (/proc/cmdline)
#   STST_INIT_NOT_PID1   1: do not insist on running as PID 1
#
# SPDX-License-Identifier: GPL-2.0-only

# shellcheck source=delta.sh
. "$STST_LIBDIR/delta.sh"
# shellcheck source=fsck.sh
. "$STST_LIBDIR/fsck.sh"

# Assembly area on the root file system; must exist as an empty directory.
rootMnt=/.stst-mnt

# rootLog <message>: also write to the kernel log, so that the message can
# be read with dmesg after the boot.
rootLog() {
	local k
	# Also the copy of /dev in the new root, for the time after the switch.
	for k in /dev/kmsg "$rootMnt/merged/dev/kmsg"; do
		if [ -w "$k" ]; then
			printf 'stst-init: %s\n' "$*" >"$k" 2>/dev/null
			return 0
		fi
	done
	return 0
}

# rootParam <name>: value of <name>=<value> on the kernel command line.
# Exit code 1 if it is not there. A parameter without "=" has the value
# "" (exit code 0).
rootParam() {
	local name w line
	name=$1
	line=
	read -r line <"${STST_CMDLINE_FILE:-/proc/cmdline}"
	set -f
	# Word splitting is intended: the kernel splits at blanks, too.
	# shellcheck disable=SC2086
	set -- $line
	set +f
	for w in "$@"; do
		case $w in
		"$name="*)
			printf '%s\n' "${w#"$name="}"
			return 0
			;;
		"$name")
			return 0
			;;
		esac
	done
	return 1
}

# rootIsRw <mount point>: is the topmost mount at <mount point> read-write?
rootIsRw() {
	local id parent dev root mp opts rest result
	result=1
	while read -r id parent dev root mp opts rest; do
		[ "$mp" = "$1" ] || continue
		case ,$opts, in
		*,rw,*) result=0 ;;
		*) result=1 ;;
		esac
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
	return $result
}

# rootMountsToTake: mount points to take into the new root, topmost only,
# in the order of the mount table.
rootMountsToTake() {
	local id parent dev root mp rest all m
	all=
	while read -r id parent dev root mp rest; do
		case $mp in
		/ | "$rootMnt" | "$rootMnt"/*) continue ;;
		esac
		all="$all $mp"
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
	for mp in $all; do
		for m in $all; do
			[ "$m" = "$mp" ] && continue
			case $mp in
			"$m"/*) continue 2 ;;
			esac
		done
		printf '%s\n' "$mp"
	done | uniq
}

# rootInactive: print why stst stays inactive (keeps still, touches
# nothing); exit code 1 if it is active. stst.mode=maint is not inactive:
# it folds what is pending first.
rootInactive() {
	if [ "$(rootParam stst)" = off ]; then
		echo stst=off
	elif [ "$(rootParam overlay)" = disable ]; then
		echo overlay=disable
	elif [ -z "$(rootParam stst.root)" ]; then
		echo 'no stst.root='
	else
		return 1
	fi
	return 0
}

# --- Deltas: fold at boot, checkpoint at shutdown -----------------------

# The -always signal files are user data of the stack root; all other names
# /.stst-* belong to stst or to one session (-once) and never go into a
# delta. deltaRsyncRun has the same list.
rootSignalNames='.stst-commit-always .stst-nocommit-always'

# rootDeltas <dir>: complete deltas in <dir>, oldest first.
rootDeltas() {
	local f
	for f in "$1"/.stst-delta.[0-9][0-9][0-9][0-9][0-9]; do
		[ -f "$f" ] && printf '%s\n' "$f"
	done
	return 0
}

# rootDeltaNext <dir>: sequence number of the next delta in <dir>.
rootDeltaNext() {
	local f n max
	max=0
	for f in $(rootDeltas "$1"); do
		n=${f##*.}
		n=$(coreGenNum "$n")
		[ "$n" -gt "$max" ] && max=$n
	done
	coreGenId $((max + 1))
}

# rootExcluded <upperdir>: top-level names of <upperdir> that stay out of
# a delta.
rootExcluded() {
	local f n
	for f in "$1"/.stst-* "$1/forcefsck"; do
		[ -e "$f" ] || [ -L "$f" ] || continue
		n=${f##*/}
		case " $rootSignalNames " in
		*" $n "*) continue ;;
		esac
		printf '%s\n' "$n"
	done
}

# rootUpperChanged <upperdir>: anything for a delta?
rootUpperChanged() {
	local f n
	for f in "$1"/* "$1"/.*; do
		n=${f##*/}
		case $n in
		'.' | '..' | forcefsck) continue ;;
		esac
		[ -e "$f" ] || [ -L "$f" ] || continue
		case $n in
		.stst-*)
			case " $rootSignalNames " in
			*" $n "*) ;;
			*) continue ;;
			esac
			;;
		esac
		return 0
	done
	return 1
}

# rootFoldView: mount everything for the fold below the assembly area:
# w (the root file system without submounts, writable), the deltas, and
# view (OverlayFS, read-only: deltas over w).
rootFoldView() {
	local d mp lowers
	mount -n -t tmpfs -o mode=0700,size=1m stst-fold "$rootMnt" &&
		mkdir "$rootMnt/w" "$rootMnt/view" &&
		mount -n --bind / "$rootMnt/w" || return 1
	lowers=
	for d in $(rootDeltas /); do
		mp=$rootMnt/${d##*/}
		if ! mkdir "$mp" || ! mount -n -t squashfs -o loop,ro "$d" "$mp"; then
			eerror "Cannot mount ${d##*/}"
			return 1
		fi
		lowers=$mp:$lowers
	done
	mount -n -t overlay -o "ro,lowerdir=$lowers$rootMnt/w" stst-fold "$rootMnt/view" &&
		mount -n --bind "$rootMnt/w" "$rootMnt/view$rootMnt" &&
		rootFoldProc
}

# rootFoldUmount: unmount what rootFoldView mounted.
# rootFoldProc: /proc in the view, for rsync there: chmod of older musl
# versions needs /proc/self/fd (Alpine 3.12).
rootFoldProc() {
	[ ! -d "$rootMnt/view/proc" ] || mount -n --bind /proc "$rootMnt/view/proc"
}
rootFoldUmount() {
	local d
	umount "$rootMnt/view/proc" 2>/dev/null
	umount "$rootMnt/view$rootMnt" 2>/dev/null
	umount "$rootMnt/view" 2>/dev/null
	for d in $(rootDeltas /); do
		umount "$rootMnt/${d##*/}" 2>/dev/null
	done
	umount "$rootMnt/w" 2>/dev/null
	umount "$rootMnt" 2>/dev/null
}

# rootFoldChecksum <fold.checksum>: print which file contents this fold
# compares: all, files (those in the deltas) or none (size and time only).
# auto: files; all if a pending delta comes from stst commit --force
# (marker /.stst-delta.<seq>.checksum, written by the checkpoint).
rootFoldChecksum() {
	local d
	case $1 in
	on)
		echo all
		return
		;;
	off)
		echo none
		return
		;;
	esac
	for d in $(rootDeltas /); do
		if [ -e "$d.checksum" ]; then
			echo all
			return
		fi
	done
	echo files
}

# rootFoldRsync: select the rsync for the fold, before anything is changed.
#
# The rsync of the view comes first: it is the state the system is going to
# have, with the latest updates and the matching libraries, and it may
# exist only in a delta. It runs with the view as root; the root file
# system is bound to $rootMnt there. The rsync of the root file system is
# the fallback, e.g. if a delta removes rsync.
rootFoldRsync() {
	if chroot "$rootMnt/view" rsync --version >/dev/null 2>&1; then
		deltaRsync="chroot $rootMnt/view rsync"
		rootFoldFrom=
		rootFoldTo=$rootMnt
	elif rsync --version >/dev/null 2>&1; then
		einfo "No usable rsync in the new state, taking the one of the root file system"
		deltaRsync=rsync
		rootFoldFrom=$rootMnt/view
		rootFoldTo=$rootMnt/w
	else
		eerror "rsync not found, neither in the deltas nor in the root file system"
		return 1
	fi
}
rootFoldFrom=
rootFoldTo=
# Set as soon as the fold may have changed the root file system.
rootFoldBegun=
# /proc is excluded: rsync would copy the attributes of the mounted one.
rootFoldRun() {
	local d
	rootFoldBegun=1
	set -- --exclude=/proc
	[ "$rootFoldSum" != all ] || set -- "$@" --checksum
	deltaFold "$rootFoldFrom" "$rootFoldTo" "$rootFoldTo/.stst-tmp" "$@" || return 1
	if [ "$rootFoldSum" = files ]; then
		set --
		for d in $(rootDeltas /); do
			set -- "$@" "$rootMnt/${d##*/}"
		done
		deltaFoldFiles "$rootFoldFrom" "$rootFoldTo" "$rootFoldTo/.stst-tmp" \
			"$rootMnt/view" "$@" || return 1
	fi
	faultPoint foldDone
	if [ "${STST_FAULT_FAIL:-}" = fold ]; then
		eerror "Fault injected: fold fails"
		return 1
	fi
	sync
}

# rootFold <fold.checksum>: fold all pending deltas into the root file
# system in one pass, before the stack is assembled. Leaves / in its
# original ro/rw state. Exit code 1 if the fold failed; the deltas stay.
# rootFoldPending: deltas to fold, or leftovers of an interrupted
# checkpoint or fold to remove.
rootFoldPending() {
	local f
	for f in /.stst-tmp /.stst-delta.*; do
		[ -e "$f" ] && return 0
	done
	return 1
}
rootFold() {
	local d m wasRw rc
	rootFoldPending || return 0
	wasRw=
	rootIsRw / && wasRw=1
	if [ -z "$wasRw" ]; then
		rootStep "Remounting the root file system read-write for the fold" \
			mount -n -o remount,rw / || return 1
	fi
	rm -f /.stst-delta.*.part
	rm -rf /.stst-tmp
	for m in /.stst-delta.*.checksum; do
		[ -e "$m" ] && [ ! -e "${m%.checksum}" ] && rm -f "$m"
	done
	rootFoldSum=$(rootFoldChecksum "$1")
	if [ "$rootFoldSum" = all ]; then
		einfo "Comparing file contents (fold.checksum=$1), reading the whole root file system"
	fi
	rc=0
	rootFoldBegun=
	if [ -n "$(rootDeltas /)" ]; then
		if mkdir /.stst-tmp && rootMkMnt &&
			rootStep "Mounting the deltas over the root file system" rootFoldView &&
			rootFoldRsync &&
			rootStep "Folding $(rootDeltas / | sed 's|.*/||' | tr '\n' ' ' | sed 's/ $//') into the root file system" \
				rootFoldRun; then
			rootFoldUmount
			for d in $(rootDeltas /); do
				rm -f "$d" "$d.checksum"
			done
			rm -rf /.stst-tmp
		else
			rootFoldUmount
			[ -n "$rootFoldBegun" ] || rm -rf /.stst-tmp
			rc=1
		fi
	fi
	sync
	# After a successful fold, rootRestart does this.
	rootFoldRo=
	if [ -z "$wasRw" ]; then
		if [ $rc -eq 0 ]; then
			rootFoldRo=1
		else
			mount -n -o remount,ro / || ewarn "Cannot remount the root file system read-only"
		fi
	fi
	if [ $rc -ne 0 ]; then
		rootLog "fold failed, pending: $(rootDeltas / | tr '\n' ' ')"
		if [ -n "$rootFoldBegun" ]; then
			ewarn "Fold failed; the root file system is partly folded, the deltas stay"
		else
			ewarn "Fold not started; the root file system is unchanged, the deltas stay"
		fi
	fi
	return $rc
}

# rootRequest <once|force|discard>: stst commit and stst discard on the root
# stack. Neither can run while the system runs; they are requested for the
# next shutdown in the runtime area (gone with a power loss, like the
# changes). The last command wins. force also commits without changes and
# makes the fold compare contents; another commit does not lower it to once.
rootRequest() {
	local f v
	if [ "$1" != discard ] && [ "$(cat "$stackRun/fsck" 2>/dev/null)" = failed ]; then
		eerror "No commit: the root file system has errors that could not be repaired"
		return 1
	fi
	f=$stackRun/request
	v=$1
	[ "$v" = once ] && [ "$(cat "$f" 2>/dev/null)" = force ] && v=force
	printf '%s\n' "$v" >"$f.new" && mv -f "$f.new" "$f" || return 1
	if [ "$v" = discard ]; then
		einfo "Discard requested for the next shutdown: nothing since the last boot will be saved"
		einfo "Until then, all changes stay in effect"
		return 0
	fi
	einfo "Checkpoint requested for the next shutdown ($v)"
	if [ ! -e /etc/runlevels/shutdown/stst-checkpoint ]; then
		ewarn "stst-checkpoint is not in the shutdown runlevel; nobody will carry out the request"
	fi
}

# rootCheckpoint: save the upper of the mounted root stack as next delta
# on the root file system (service stst-checkpoint, after killprocs).
rootCheckpoint() {
	local name rc
	if ! name=$(stackRecordFindTarget /) || [ -z "$name" ]; then
		einfo "No root stack, no checkpoint"
		return 0
	fi
	stackRecordRead "$(stackRecordFile "$name")" && stackSetup || return 1
	einfo "Checkpoint of the root stack"
	eindent
	rootCheckpointSteps
	rc=$?
	eoutdent
	return $rc
}

# rootForceFsck: a request for a check at the next boot (/forcefsck in the
# running system) goes directly to the root file system, independent of a
# commit. stst-init finds it there before the fold. A delta never contains
# the file: the fold would bring it back after every check.
rootForceFsck() {
	[ -e "$stackLower/forcefsck" ] && return 0
	rootStep "Requesting a file system check for the next boot" rootForceFsckWrite
}
rootForceFsckWrite() {
	local rc
	mount -n -o remount,rw "$stackLower" || return 1
	: >"$stackLower/forcefsck" && sync
	rc=$?
	mount -n -o remount,ro "$stackLower" || rc=1
	return $rc
}

rootCheckpointSteps() {
	local upper seq part rc force
	upper=$stackUpperPath/upper
	if ! coreIsMountType "$stackUpperPath" tmpfs || [ ! -d "$upper" ] ||
		[ -z "$(coreMountsAt "$stackLower")" ]; then
		eerror "$stackUpperPath or $stackLower is not mounted any more"
		eerror "localmount must not stop before the checkpoint: stst-checkpoint belongs in the shutdown runlevel (rc-update -u updates the dependencies)"
		return 1
	fi
	if [ "$(cat "$stackRun/fsck" 2>/dev/null)" = failed ]; then
		eerror "No checkpoint: the root file system has errors that could not be repaired"
		eerror "The changes since the last boot are lost"
		[ ! -e /forcefsck ] ||
			eerror "/forcefsck is not passed on; use forcefsck on the kernel command line"
		return 1
	fi
	[ ! -e /forcefsck ] || rootForceFsck
	# A request with stst commit or stst discard wins over commit= and all
	# signal files.
	force=
	case $(cat "$stackRun/request" 2>/dev/null) in
	force)
		einfo "Checkpoint forced by stst commit --force"
		force=1
		;;
	once) einfo "Checkpoint requested by stst commit" ;;
	discard)
		einfo "No checkpoint: discard requested by stst discard"
		stackSignalsRemoveOnce
		return 0
		;;
	*)
		if ! stackWantsCommit; then
			einfo "No checkpoint (commit=${STST_COMMIT:-$ststDef_commit})"
			stackSignalsRemoveOnce
			return 0
		fi
		;;
	esac
	stackSignalsRemoveOnce
	# Before the check for changes: a hook may create or remove files.
	stackAction=checkpoint
	stackHooks preCheckpoint
	if ! rootUpperChanged "$upper"; then
		if [ -z "$force" ]; then
			einfo "No changes in the upper stage, no checkpoint"
			return 0
		fi
		einfo "No changes: the forced checkpoint is empty, the fold will only compare"
	fi
	seq=$(rootDeltaNext "$stackLower")
	part=$stackLower/.stst-delta.$seq.part
	rootStep "Remounting $stackLower read-write" mount -n -o remount,rw "$stackLower" ||
		return 1
	# A forced commit gets a fold with content comparison
	# (fold.checksum=auto); the marker comes before the delta.
	# shellcheck disable=SC2046
	rootStep "Writing delta $seq" deltaBuild "$upper" "$part" $(rootExcluded "$upper") &&
		{ [ -z "$force" ] || : >"$stackLower/.stst-delta.$seq.checksum"; } &&
		sync && faultPoint checkpointRename &&
		rootStep "Sealing delta $seq" mv -f "$part" "$stackLower/.stst-delta.$seq" &&
		sync
	rc=$?
	if [ $rc -eq 0 ]; then
		rm -f "$stackRun/request"
	else
		rm -f "$part" "$stackLower/.stst-delta.$seq.checksum"
	fi
	rootStep "Remounting $stackLower read-only" mount -n -o remount,ro "$stackLower" ||
		rc=1
	return $rc
}

# --- Assembly and rollback ------------------------------------------------

# State for the rollback.
rootWasRw=
rootDidRo=
rootBound=
rootMovedParts=
rootRunMounted=
# Content comparison in the fold (see rootFoldChecksum).
rootFoldSum=
rootFoldRo=
# Deltas stacked as lower layers after a failed fold: mount points below
# the assembly area, newest first.
rootDeltaLayers=

# rootRollback: undo what rootAssemble has done so far.
rootRollback() {
	local mp
	ewarn "Rolling back the root stack"
	if [ -n "$rootMovedParts" ]; then
		mount -n --move "$rootMnt/merged$rootMnt/rw" "$rootMnt/rw" 2>/dev/null
		mount -n --move "$rootMnt/merged$rootMnt/lower" "$rootMnt/lower" 2>/dev/null
		for mp in $rootDeltaLayers; do
			mount -n --move "$rootMnt/merged$rootMnt/$mp" "$rootMnt/$mp" 2>/dev/null
		done
	fi
	[ -n "$rootRunMounted" ] && umount "$rootMnt/merged/run" 2>/dev/null
	for mp in $rootBound; do
		umount -l "$rootMnt/merged$mp" 2>/dev/null ||
			ewarn "Cannot unmount the copy of $mp"
	done
	umount "$rootMnt/merged" 2>/dev/null
	for mp in $rootDeltaLayers; do
		umount "$rootMnt/$mp" 2>/dev/null
	done
	umount "$rootMnt/rw" 2>/dev/null
	umount "$rootMnt/lower" 2>/dev/null
	umount "$rootMnt" 2>/dev/null
	if [ -n "$rootDidRo" ] && [ -n "$rootWasRw" ]; then
		mount -n -o remount,rw / || ewarn "Cannot remount the root file system read-write"
	fi
	rootBound=
	rootMovedParts=
	rootRunMounted=
	rootDeltaLayers=
	return 0
}

# rootStep <description> <command> [<arguments>...]: run one step, report
# it on the console and in the kernel log.
rootStep() {
	local what rc
	what=$1
	shift
	ebegin "$what"
	"$@"
	rc=$?
	eend $rc || rootLog "FAILED: $what"
	return $rc
}

rootModules() {
	grep -qw overlay /proc/filesystems && return 0
	modprobe overlay 2>/dev/null
	grep -qw overlay /proc/filesystems
}

rootMkMnt() {
	[ -d "$rootMnt" ] || mkdir "$rootMnt"
}

rootContainer() {
	mount -n -t tmpfs -o mode=0755,size=1m stst-mnt "$rootMnt" &&
		mkdir "$rootMnt/lower" "$rootMnt/rw" "$rootMnt/merged"
}

rootUpper() {
	mount -n -t tmpfs -o "$(coreListCommas "$(coreOptValue upper.opts)")" \
		stst-upper:root "$rootMnt/rw" &&
		mkdir -m 0755 "$rootMnt/rw/upper" "$rootMnt/rw/work" &&
		printf 'plain\n' >"$rootMnt/rw/base" || return 1
	[ -z "$fsckForwardForce" ] || : >"$rootMnt/rw/upper/forcefsck"
}

# rootDeltaLayersMount: after a failed fold, the pending deltas become
# lower layers above the partly folded root file system; they hide what
# the fold did halfway.
rootDeltaLayersMount() {
	local d mp
	for d in $(rootDeltas "$rootMnt/lower"); do
		mp=${d##*/}
		mkdir "$rootMnt/$mp" &&
			mount -n -t squashfs -o loop,ro "$d" "$rootMnt/$mp" || return 1
		rootDeltaLayers="$mp $rootDeltaLayers"
	done
	return 0
}

rootLowerdirs() {
	local mp l
	l=
	for mp in $rootDeltaLayers; do
		l="$l$rootMnt/$mp:"
	done
	printf '%s%s\n' "$l" "$rootMnt/lower"
}

rootOverlay() {
	mount -n -t overlay -o "lowerdir=$(rootLowerdirs),upperdir=$rootMnt/rw/upper,workdir=$rootMnt/rw/work,$(coreListCommas "$(coreOptValue ovl.opts)")" \
		stst:root@plain "$rootMnt/merged"
}

# The mounts are copied (rbind), not moved: the tools in a separate /usr
# must stay usable up to the switch and for a rollback. Detaching the old
# root after pivot_root drops the originals.
rootBindMounts() {
	local mp
	for mp in $(rootMountsToTake); do
		mkdir -p "$rootMnt/merged$mp" &&
			mount -n --rbind "$mp" "$rootMnt/merged$mp" || return 1
		rootBound="$mp $rootBound"
	done
	return 0
}

rootRun() {
	case " $rootBound " in
	*" /run "*) return 0 ;;
	esac
	mkdir -p "$rootMnt/merged/run" &&
		mount -n -t tmpfs -o "mode=0755,nosuid,nodev,size=${STST_RUNSIZE:-$ststDefRunsize}" \
			run "$rootMnt/merged/run" || return 1
	rootRunMounted=1
}

rootRecord() {
	local run rc
	run=$stackRun
	stackRun=$rootMnt/merged$run
	stackRecordWrite && printf '%s\n' "$fsckResult" >"$stackRun/fsck"
	rc=$?
	stackRun=$run
	return $rc
}

rootMoveParts() {
	mkdir -p "$rootMnt/merged$rootMnt/lower" "$rootMnt/merged$rootMnt/rw" \
		"$rootMnt/merged$rootMnt/old" || return 1
	mount -n --move "$rootMnt/lower" "$rootMnt/merged$rootMnt/lower" || return 1
	rootMovedParts=1
	mount -n --move "$rootMnt/rw" "$rootMnt/merged$rootMnt/rw" || return 1
	local mp
	for mp in $rootDeltaLayers; do
		mkdir -p "$rootMnt/merged$rootMnt/$mp" &&
			mount -n --move "$rootMnt/$mp" "$rootMnt/merged$rootMnt/$mp" || return 1
	done
}

# rootAssemble <options>: build the root stack up to (excluding) the
# switch. Exit code 1 after a rollback.
rootDeltaLayersStep() {
	[ -z "$(rootDeltas "$rootMnt/lower")" ] && return 0
	rootStep "Pending deltas as lower layers: $(rootDeltas "$rootMnt/lower" | sed 's|.*/||' | tr '\n' ' ' | sed 's/ $//')" \
		rootDeltaLayersMount
}

# rootConfig <options>: configuration of the root stack.
rootConfig() {
	case ,$1, in
	*,name=*) ;;
	*) set -- "name=root,$1" ;;
	esac
	configParse / / "$1,lower=$rootMnt/lower,upper.path=$rootMnt/rw"
}

rootAssemble() {
	rootConfig "$1" && stackSetup || return 1
	STST_MANAGED_BY=stst-init
	STST_DEFINED_BY='kernel cmdline'
	if [ "$storePlugin" != plain ] || [ "$upperPlugin" != tmpfs ]; then
		eerror "The root stack supports store=plain with upper=tmpfs only in this stage"
		return 1
	fi

	rootIsRw / && rootWasRw=1
	rootStep "Loading the overlay module if needed" rootModules || return 1
	rootStep "Assembly area $rootMnt" rootMkMnt || return 1
	# pivot_root refuses shared mounts; an early boot has no use for
	# propagation anyway.
	mount -n --make-rprivate / 2>/dev/null
	rootStep "Remounting the root file system read-only" mount -n -o remount,ro / ||
		return 1
	rootDidRo=1
	rootStep "Mounting the assembly area" rootContainer || {
		rootRollback
		return 1
	}
	if rootStep "Generation: root file system read-only at $rootMnt/lower" \
		storeCall genMount plain "$rootMnt/lower" &&
		rootStep "Upper tmpfs ($(coreListCommas "$(coreOptValue upper.opts)"))" rootUpper &&
		rootDeltaLayersStep &&
		rootStep "Overlay stst:root@plain" rootOverlay &&
		rootStep "Taking the mounts into the new root" rootBindMounts &&
		rootStep "Mounting tmpfs at /run" rootRun &&
		rootStep "Runtime record $stackRun/stack" rootRecord &&
		rootStep "Moving $rootMnt/lower and $rootMnt/rw into the new root" rootMoveParts; then
		return 0
	fi
	rootRollback
	return 1
}

# rootConsole <dev directory>: connect the standard streams to the console
# device, for the init that is started next.
#
# With console=<tty> on the kernel command line, the Alpine initramfs opens
# <tty> itself for the init. When killprocs ends the getty on the same tty
# at shutdown, the kernel hangs up all its open descriptors, and no service
# of the shutdown runlevel can be seen any more. /dev/console is exempt.
# The check runs in a subshell: a failed redirection would end PID 1.
rootConsole() {
	[ -t 1 ] && (: <>"$1/console") 2>/dev/null || return 0
	exec 0<>"$1/console" 1>&0 2>&0
}

# rootRestart [<arguments>...]: after a successful fold, start stst-init
# again, with the new programs.
#
# If the fold has replaced the shell or its libraries (an update of busybox
# or musl), this process still runs the old, deleted files. As long as they
# are in use, the kernel refuses to remount the root file system read-only
# ("Resource busy"), and the stack could not be assembled. There is nothing
# left to fold, so this happens only once.
rootRestart() {
	if [ "$$" != 1 ] || [ ! -x "$0" ] || [ -n "$(rootDeltas /)" ]; then
		rootFoldRestoreRo "$rootFoldRo"
		return 0
	fi
	[ -n "$procOwn" ] && umount /proc
	STST_FOLD_RO=$rootFoldRo
	STST_FSCK_DONE=$fsckResult
	STST_FSCK_FORWARD=$fsckForwardForce
	export STST_FOLD_RO STST_FSCK_DONE STST_FSCK_FORWARD
	exec "$0" "$@"
}

# rootSignalsDrop: the -once signal files belong to one session and live in
# its upper. Found in the root file system, they come from a maintenance,
# where there is nothing to commit. Every start removes them.
rootSignalsDrop() {
	[ -e /.stst-commit-once ] || [ -e /.stst-nocommit-once ] || return 0
	rootStep "Removing -once signal files from the root file system" rootSignalsDropFiles
}
rootSignalsDropFiles() {
	local ro rc
	ro=
	if ! rootIsRw /; then
		mount -n -o remount,rw / || return 1
		ro=1
	fi
	rm -f /.stst-commit-once /.stst-nocommit-once && sync
	rc=$?
	rootFoldRestoreRo "$ro"
	return $rc
}

# rootFoldRestoreRo <flag>: read-only again, if it was before the fold.
rootFoldRestoreRo() {
	[ -z "$1" ] || mount -n -o remount,ro / ||
		ewarn "Cannot remount the root file system read-only"
}

# rootFail <onerror> <init> [<arguments>...]: after a failed assembly.
rootFail() {
	local onerror init
	onerror=$1
	init=$2
	shift 2
	rootLog "root stack not assembled, onerror=$onerror"
	case $onerror in
	shell)
		eerror "Root stack not assembled, starting a shell"
		exec /bin/sh
		;;
	panic)
		eerror "Root stack not assembled, giving up (kernel panic)"
		exit 1
		;;
	*)
		ewarn "Root stack not assembled, booting the original root file system"
		rootConsole /dev
		exec "$init" "$@"
		;;
	esac
}

# rootMain [<arguments of init>...]
rootMain() {
	local procOwn init onerror opts why sum fsck
	: "${PATH:=/sbin:/bin:/usr/sbin:/usr/bin}"
	procOwn=
	if [ ! -r /proc/self/mountinfo ]; then
		mount -n -t proc proc /proc && procOwn=1
	fi
	# Started again after the check of the root file system.
	if [ -n "${STST_FSCK_PROC+x}" ]; then
		procOwn=$STST_FSCK_PROC
		unset STST_FSCK_PROC
	fi
	coreMsgInit
	# Started again by rootRestart.
	if [ -n "${STST_FOLD_RO+x}" ]; then
		rootFoldRestoreRo "$STST_FOLD_RO"
		unset STST_FOLD_RO
	fi
	init=$(rootParam stst.init) || init=$(rootParam originit) || init=/sbin/init

	if [ "$$" != 1 ] && [ "${STST_INIT_NOT_PID1:-}" != 1 ]; then
		eerror "stst-init must run as PID 1 (init=/sbin/stst-init on the kernel command line)"
		return 1
	fi

	if why=$(rootInactive); then
		einfo "stst inactive ($why), starting $init on the root file system as mounted"
		rootLog "inactive ($why), starting $init"
		[ -n "$procOwn" ] && umount /proc
		exec "$init" "$@"
	fi

	# A typing error must not go unnoticed: it starts the stack instead of
	# the maintenance.
	case $(rootParam stst.mode) in
	'' | stacked | maint) ;;
	*)
		ewarn "Unknown stst.mode=$(rootParam stst.mode) (stacked, maint), taking stacked"
		rootLog "unknown stst.mode=$(rootParam stst.mode), taking stacked"
		;;
	esac

	opts=$(rootParam stst.root)
	# Invalid options are reported by the assembly; check and fold then
	# take the defaults.
	sum=auto
	fsck=auto
	if rootConfig "$opts" >/dev/null 2>&1; then
		sum=$(coreOptValue fold.checksum)
		fsck=$(coreOptValue fsck)
	fi
	fsckMain "$fsck" "$@"
	if [ "$fsckResult" = failed ]; then
		# Error mode: nothing writes to the damaged file system.
		! rootFoldPending ||
			ewarn "No fold into a damaged root file system, the deltas stay"
	else
		rootSignalsDrop
	fi
	if [ "$fsckResult" != failed ] && rootFoldPending; then
		if [ -n "$(rootDeltas /)" ]; then
			einfo "Folding pending deltas into the root file system"
		else
			einfo "Removing the leftovers of an interrupted checkpoint or fold"
		fi
		eindent
		if rootFold "$sum"; then
			eoutdent
			rootRestart "$@"
		fi
		eoutdent
	fi

	if [ "$(rootParam stst.mode)" = maint ]; then
		einfo "Maintenance (stst.mode=maint), starting $init on the root file system as mounted"
		rootLog "maintenance, starting $init"
		rootConsole /dev
		[ -n "$procOwn" ] && umount /proc
		exec "$init" "$@"
	fi

	onerror=$(rootParam stst.onerror) || onerror=init
	einfo "Assembling root stack ($opts)"
	eindent
	if ! rootAssemble "$opts"; then
		eoutdent
		rootFail "$onerror" "$init" "$@"
	fi
	eoutdent

	rootLog "root stack assembled, starting $init"
	cd "$rootMnt/merged" || rootFail "$onerror" "$init" "$@"
	if ! pivot_root . ".$rootMnt/old"; then
		eerror "pivot_root failed"
		cd /
		rootRollback
		rootFail "$onerror" "$init" "$@"
	fi
	umount -l ".$rootMnt/old" 2>/dev/null && rmdir ".$rootMnt/old" 2>/dev/null
	rootConsole ./dev
	exec chroot . "$init" "$@"
}
