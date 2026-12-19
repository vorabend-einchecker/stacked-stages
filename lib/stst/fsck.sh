# shellcheck shell=sh
# The fsck* variables are the result for lib/stst/root.sh, which provides
# rootMnt and procOwn.
# shellcheck disable=SC2034,SC2154
#
# stst - check of the root file system before the root stack is built
#
# With an active root stack, the fsck service of OpenRC cannot check the
# file system that carries the root and the deltas: it lies hidden below
# the overlay. So stst-init does it, before the fold and the assembly, in
# the way of OpenRC (doc/design.rst, "Dateisystem-Prüfung der unteren
# Schicht"). What depends on the file system type is in the plugins
# lib/stst/fsck/<type>.sh, "default" for all others.
#
# SPDX-License-Identifier: GPL-2.0-only

# Result: clean, repaired, failed, unable (no check possible) or off.
fsckResult=off
# Set if the check was forced with /forcefsck and was successful; the file
# is then handed on to OpenRC in the stack.
fsckForwardForce=

# fsckEval <exit code>: result for a (usual) exit code of fsck. It is a bit
# mask; the reactions are those of OpenRC.
fsckEval() {
	case $1 in
	0) echo clean ;;
	1) echo repaired ;;
	2 | 3) echo reboot ;;
	8) echo unable ;;
	*) echo failed ;;
	esac
}

# fsckRoot: device, type and options of the root mount, from mountinfo.
# Sets fsckDev, fsckNum (major:minor), fsckType, fsckSubtree, fsckOpts.
fsckRoot() {
	local id parent num root mp opts rest tail
	fsckDev=
	while read -r id parent num root mp opts rest; do
		[ "$mp" = / ] || continue
		case $rest in
		'- '*) tail=${rest#- } ;;
		*) tail=${rest#* - } ;;
		esac
		fsckNum=$num
		fsckSubtree=$root
		fsckOpts=$opts
		fsckType=${tail%% *}
		tail=${tail#* }
		fsckDev=${tail%% *}
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
	[ -n "$fsckDev" ] || return 1
	[ -b "$fsckDev" ] && return 0
	# /dev/root and the like: the kernel has mounted the root itself.
	case $fsckNum in
	0:*) return 1 ;;
	esac
	fsckDev=/dev/stst-root
	[ -b "$fsckDev" ] ||
		mknod "$fsckDev" b "${fsckNum%:*}" "${fsckNum#*:}" 2>/dev/null
}

# fsckPluginFor <type>: name of the plugin.
fsckPluginFor() {
	if coreIsName "$1" && [ -r "$STST_LIBDIR/fsck/$1.sh" ]; then
		printf '%s\n' "$1"
	else
		echo default
	fi
}

# fsckLibs <program>: the shared libraries of a program, with the loader.
# ldd is missing on small systems; the loaders of musl and glibc do the same
# with --list. Nothing is printed for a static program.
fsckLibs() {
	local l
	for l in /lib/ld-musl-*.so.1 /lib64/ld-linux*.so.* /lib/ld-linux*.so.*; do
		[ -x "$l" ] || continue
		if "$l" --list "$1" >/dev/null 2>&1; then
			"$l" --list "$1" | grep -o '/[^ )]*' | sort -u
			return 0
		fi
	done
}

# fsckCopy <dir> <program>: copy a program with its libraries to the same
# places below <dir>, and a link to it into <dir>/bin.
fsckCopy() {
	local p f
	p=$(command -v "$2") || return 1
	case $p in
	/*) ;;
	*)
		# A builtin of the shell; there is also a program.
		for f in /bin /sbin /usr/bin /usr/sbin; do
			[ -x "$f/$2" ] && p=$f/$2 && break
		done
		case $p in
		/*) ;;
		*) return 1 ;;
		esac
		;;
	esac
	p=$(readlink -f "$p")
	for f in "$p" $(fsckLibs "$p"); do
		[ -e "$1$f" ] && continue
		mkdir -p "$1${f%/*}" && cp -L "$f" "$1$f" || return 1
	done
	[ -e "$1/bin/$2" ] || ln -s "$p" "$1/bin/$2"
}

# fsckPrepare <dir> <program>: fill the tmpfs at <dir> and try it.
fsckPrepare() {
	local p
	mount -n -t tmpfs -o mode=0755 stst-fsck "$1" &&
		mkdir "$1/bin" "$1/old" || return 1
	for p in sh mount umount pivot_root chroot "$2"; do
		fsckCopy "$1" "$p" || return 1
	done
	[ ! -r /etc/ld.so.cache ] ||
		{ mkdir -p "$1/etc" && cp /etc/ld.so.cache "$1/etc/"; } || return 1
	cp "$STST_LIBDIR/fsck-detached.sh" "$1/stage" || return 1
	chroot "$1" /bin/sh -c : && chroot "$1" /bin/mount >/dev/null 2>&1
	[ $? -ne 127 ]
}

# fsckDetach <command> <type> <init arguments>...: check the root file
# system while it is unmounted.
#
# Moves to a tmpfs and goes on there with fsck-detached.sh, which starts
# stst-init again; so this function only returns if that is not possible,
# with everything as before.
fsckDetach() {
	local cmd type dir d m moved flags
	cmd=$1
	type=$2
	shift 2
	if [ "$$" != 1 ] || [ ! -x "$0" ] || [ "$fsckSubtree" != / ]; then
		ewarn "The root file system cannot be unmounted for the check"
		return 1
	fi
	dir=
	for d in "$rootMnt" /mnt /run /tmp; do
		[ -d "$d" ] && [ -z "$(coreMountsAt "$d")" ] && dir=$d && break
	done
	if [ -z "$dir" ]; then
		ewarn "No free directory for the check"
		return 1
	fi
	mount -n --make-rprivate / 2>/dev/null
	if ! rootStep "Copying ${cmd%% *} to the RAM" fsckPrepare "$dir" "${cmd%% *}"; then
		umount "$dir" 2>/dev/null
		return 1
	fi

	# The options of the mount itself (noatime, ...) and those for the file
	# system that the kernel or the initramfs has got as rootflags=.
	FD_OPTSMIN=ro
	rootIsRw / && FD_OPTSMIN=rw
	FD_OPTS=$fsckOpts
	flags=$(rootParam rootflags) && [ -n "$flags" ] && FD_OPTS=$flags,$fsckOpts
	FD_CMD=$cmd
	FD_DEV=$fsckDev
	FD_TYPE=$type
	FD_DIR=$dir
	FD_INIT=$0
	FD_PATH=$PATH
	FD_ONERROR=$(rootParam stst.onerror)
	FD_MOUNTS=$(rootMountsToTake | while read -r m; do
		[ "$m" = "$dir" ] || printf '%s ' "$m"
	done)
	export FD_CMD FD_DEV FD_TYPE FD_OPTS FD_OPTSMIN FD_DIR FD_INIT FD_PATH FD_ONERROR FD_MOUNTS
	STST_FSCK_PROC=$procOwn
	export STST_FSCK_PROC

	moved=
	for m in $FD_MOUNTS; do
		if ! mkdir -p "$dir$m" || ! mount -n --move "$m" "$dir$m"; then
			ewarn "Cannot move $m for the check"
			fsckUndo "$dir" "$moved"
			return 1
		fi
		moved="$m $moved"
	done
	if ! cd "$dir" || ! "$dir/bin/pivot_root" . old; then
		cd /
		ewarn "pivot_root for the check failed"
		fsckUndo "$dir" "$moved"
		return 1
	fi
	exec chroot . /bin/sh /stage "$@"
}

# fsckUndo <dir> <moved mounts>
fsckUndo() {
	local m
	for m in $2; do
		mount -n --move "$1$m" "$m"
	done
	umount "$1"
	unset STST_FSCK_PROC
}

# fsckReboot: the kernel still has the old data of the repaired file system.
fsckReboot() {
	ewarn "Root file system repaired, rebooting"
	rootLog "fsck has repaired the root file system, reboot"
	reboot -f
	# Only if that did not work.
	sleep 5
	return 1
}

# fsckMounted <command>: check the root file system mounted read-only.
# Sets fsckRc; exit code 1 if it is not possible.
fsckMounted() {
	if rootIsRw /; then
		fsckWasRw=1
		# Never check a file system mounted read-write.
		if ! mount -n -o remount,ro /; then
			ewarn "Cannot remount the root file system read-only, no check"
			fsckWasRw=
			return 1
		fi
	fi
	# shellcheck disable=SC2086
	$1 "$fsckDev"
	fsckRc=$?
}
fsckWasRw=

# fsckMain <auto|force|off> <init arguments>...: check the root file
# system. Sets fsckResult and fsckForwardForce. May restart stst-init or
# reboot.
fsckMain() {
	local mode forced plugin cmd
	mode=$1
	shift
	# Started again after the fold.
	if [ -n "${STST_FSCK_DONE:-}" ]; then
		fsckResult=$STST_FSCK_DONE
		fsckForwardForce=${STST_FSCK_FORWARD:-}
		unset STST_FSCK_DONE STST_FSCK_FORWARD
		return 0
	fi
	forced=
	if [ -e /forcefsck ] || rootParam forcefsck >/dev/null; then
		forced=1
	fi
	if [ "$mode" = off ]; then
		[ -z "$forced" ] || ewarn "fsck=off: the request for a forced check is ignored"
		fsckResult=off
		return 0
	fi
	[ -z "$forced" ] || mode=force
	if ! fsckRoot; then
		einfo "The root file system has no block device, no check"
		fsckResult=off
		return 0
	fi
	plugin=$(fsckPluginFor "$fsckType")
	pluginLoad fsck "$plugin"
	cmd=$(pluginCall fsck "$plugin" command "$fsckType" "$mode")

	fsckRc=
	if [ -n "${STST_FSCK_DIR:-}" ]; then
		# Back from the check of the unmounted file system.
		umount "$STST_FSCK_DIR" || umount -l "$STST_FSCK_DIR"
		fsckRc=${STST_FSCK_RC:-8}
		unset STST_FSCK_RC STST_FSCK_DIR
	else
		if [ "$mode" = force ]; then
			einfo "Checking the root file system ($cmd $fsckDev, forced)"
		else
			einfo "Checking the root file system ($cmd $fsckDev)"
		fi
		if ! command -v "${cmd%% *}" >/dev/null 2>&1; then
			ewarn "${cmd%% *} not found, the root file system is not checked"
			fsckRc=8
		elif [ "$(pluginCall fsck "$plugin" caps)" = detached ]; then
			eindent
			fsckDetach "$cmd" "$fsckType" "$@"
			eoutdent
			fsckRc=8
		else
			fsckMounted "$cmd" || fsckRc=8
		fi
	fi
	fsckRc=$(pluginCall fsck "$plugin" result "$fsckRc")
	fsckResult=$(fsckEval "$fsckRc")

	if [ "$fsckResult" = reboot ]; then
		# The second run does not replace the reboot. It shows that the
		# repair was successful; without that, the reboot could repeat
		# for ever. It must be forced: the first one has marked the file
		# system as clean.
		ewarn "Root file system repaired, checking again before the reboot"
		cmd=$(pluginCall fsck "$plugin" command "$fsckType" force)
		fsckResult=failed
		if fsckMounted "$cmd" &&
			[ "$(fsckEval "$(pluginCall fsck "$plugin" result "$fsckRc")")" = clean ]; then
			fsckReboot || eerror "The reboot failed"
		fi
	fi

	case $fsckResult in
	clean) einfo "Root file system: no errors reported" ;;
	repaired) ewarn "Root file system repaired" ;;
	unable) ewarn "Root file system not checked (exit code $fsckRc)" ;;
	failed)
		eerror "The root file system has errors that could not be repaired (exit code $fsckRc)"
		;;
	esac
	rootLog "fsck: $fsckResult (exit code $fsckRc)"
	if [ -n "$fsckWasRw" ] && [ "$fsckResult" != failed ]; then
		mount -n -o remount,rw / || ewarn "Cannot remount the root file system read-write"
	fi
	[ -z "$forced" ] || fsckForceDone
}

# fsckForceDone: after a successful check, remove /forcefsck from the root
# file system, and hand it on to OpenRC, which checks the other file systems
# and removes it from the stack. In maintenance there is no stack, OpenRC
# finds the file itself.
fsckForceDone() {
	local ro
	case $fsckResult in
	clean | repaired) ;;
	*) return 0 ;;
	esac
	[ "$(rootParam stst.mode)" != maint ] && [ -e /forcefsck ] || return 0
	fsckForwardForce=1
	ro=
	if ! rootIsRw /; then
		ro=1
		mount -n -o remount,rw / || return 0
	fi
	rm -f /forcefsck
	sync
	[ -z "$ro" ] || mount -n -o remount,ro / ||
		ewarn "Cannot remount the root file system read-only"
}
