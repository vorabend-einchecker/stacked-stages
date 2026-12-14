# shellcheck shell=sh
# The STST_* variables are read by stackSetup and the record; the plugin
# variables are set by stackSetup.
# shellcheck disable=SC2034,SC2154
#
# stst - root stack (stst-init)
#
# stst-init runs as PID 1 after the root file system is mounted, with or
# without an initramfs (init=/sbin/stst-init). It assembles the root
# stack, takes the existing mounts into it, switches to it with
# pivot_root and starts the original init (doc/design.rst, "Root-Stapel
# und Bootkette"). This stage supports store=plain with upper=tmpfs.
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

# rootInactive: print why stst stays inactive; exit code 1 if it is active.
rootInactive() {
	if [ "$(rootParam stst)" = off ]; then
		echo stst=off
	elif [ "$(rootParam overlay)" = disable ]; then
		echo overlay=disable
	elif [ "$(rootParam stst.mode)" = maint ]; then
		echo stst.mode=maint
	elif [ -z "$(rootParam stst.root)" ]; then
		echo 'no stst.root='
	else
		return 1
	fi
	return 0
}

# --- Assembly and rollback ------------------------------------------------

# State for the rollback.
rootWasRw=
rootDidRo=
rootBound=
rootMovedParts=
rootRunMounted=

# rootRollback: undo what rootAssemble has done so far.
rootRollback() {
	local mp
	ewarn "Rolling back the root stack"
	if [ -n "$rootMovedParts" ]; then
		mount -n --move "$rootMnt/merged$rootMnt/rw" "$rootMnt/rw" 2>/dev/null
		mount -n --move "$rootMnt/merged$rootMnt/lower" "$rootMnt/lower" 2>/dev/null
	fi
	[ -n "$rootRunMounted" ] && umount "$rootMnt/merged/run" 2>/dev/null
	for mp in $rootBound; do
		umount -l "$rootMnt/merged$mp" 2>/dev/null ||
			ewarn "Cannot unmount the copy of $mp"
	done
	umount "$rootMnt/merged" 2>/dev/null
	umount "$rootMnt/rw" 2>/dev/null
	umount "$rootMnt/lower" 2>/dev/null
	umount "$rootMnt" 2>/dev/null
	if [ -n "$rootDidRo" ] && [ -n "$rootWasRw" ]; then
		mount -n -o remount,rw / || ewarn "Cannot remount the root file system read-write"
	fi
	rootBound=
	rootMovedParts=
	rootRunMounted=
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
		printf 'plain\n' >"$rootMnt/rw/base"
}

rootOverlay() {
	mount -n -t overlay -o "lowerdir=$rootMnt/lower,upperdir=$rootMnt/rw/upper,workdir=$rootMnt/rw/work,$(coreListCommas "$(coreOptValue ovl.opts)")" \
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
	local run
	run=$stackRun
	stackRun=$rootMnt/merged$run
	stackRecordWrite
	stackRun=$run
}

rootMoveParts() {
	mkdir -p "$rootMnt/merged$rootMnt/lower" "$rootMnt/merged$rootMnt/rw" \
		"$rootMnt/merged$rootMnt/old" || return 1
	mount -n --move "$rootMnt/lower" "$rootMnt/merged$rootMnt/lower" || return 1
	rootMovedParts=1
	mount -n --move "$rootMnt/rw" "$rootMnt/merged$rootMnt/rw" || return 1
}

# rootAssemble <options>: build the root stack up to (excluding) the
# switch. Exit code 1 after a rollback.
rootAssemble() {
	case ,$1, in
	*,name=*) ;;
	*) set -- "name=root,$1" ;;
	esac
	configParse / / "$1,lower=$rootMnt/lower,upper.path=$rootMnt/rw" &&
		stackSetup || return 1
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
		exec "$init" "$@"
		;;
	esac
}

# rootMain [<arguments of init>...]
rootMain() {
	local procOwn init onerror opts why
	: "${PATH:=/sbin:/bin:/usr/sbin:/usr/bin}"
	procOwn=
	if [ ! -r /proc/self/mountinfo ]; then
		mount -n -t proc proc /proc && procOwn=1
	fi
	coreMsgInit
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

	opts=$(rootParam stst.root)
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
	exec chroot . "$init" "$@"
}
