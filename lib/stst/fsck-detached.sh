#!/bin/sh
#
# stst - check of the root file system while it is unmounted
#
# Started by fsckDetach (lib/stst/fsck.sh) as PID 1 with a small tmpfs as
# root; the root file system is mounted at /old. Unmounts it, runs the
# check, mounts it again, goes back and starts stst-init again. Nothing but
# this shell and the programs copied by fsckDetach can be used here.
#
# Input (environment):
#   FD_CMD      check command without the device
#   FD_DEV      device of the root file system
#   FD_TYPE     file system type
#   FD_OPTS     mount options, best choice
#   FD_OPTSMIN  mount options, if FD_OPTS is refused
#   FD_MOUNTS   mount points moved here, to be moved back
#   FD_DIR      directory of the root file system for this tmpfs
#   FD_INIT     stst-init
#   FD_PATH     PATH for stst-init
#   FD_ONERROR  stst.onerror
#
# Result for stst-init: STST_FSCK_RC (exit code of the check), STST_FSCK_DIR.
#
# SPDX-License-Identifier: GPL-2.0-only

PATH=/bin:/sbin:/usr/bin:/usr/sbin
export PATH
rc=8
if umount /old; then
	# shellcheck disable=SC2086
	$FD_CMD "$FD_DEV"
	rc=$?
	if ! mount -n -t "$FD_TYPE" -o "$FD_OPTS" "$FD_DEV" /old 2>/dev/null &&
		! mount -n -t "$FD_TYPE" -o "$FD_OPTSMIN" "$FD_DEV" /old; then
		echo " * ERROR: cannot mount $FD_DEV again after the check (exit code $rc)"
		[ "$FD_ONERROR" = panic ] && exit 1
		echo " * There is no root file system. This is a shell in the RAM, with"
		echo " * $FD_CMD. Mount the root file system at /old and leave"
		echo " * the shell with \"exit\" to go on."
		sh
		# Going on without it would be the end of PID 1, too.
		[ -x "/old$FD_INIT" ] || exit 1
	fi
else
	echo " * WARNING: the root file system cannot be unmounted, no check"
fi
for m in $FD_MOUNTS; do
	mount -n --move "$m" "/old$m"
done
cd /old || exit 1
pivot_root . ".$FD_DIR" || exit 1
STST_FSCK_RC=$rc
STST_FSCK_DIR=$FD_DIR
init=$FD_INIT
PATH=$FD_PATH
export STST_FSCK_RC STST_FSCK_DIR PATH
unset FD_CMD FD_DEV FD_TYPE FD_OPTS FD_OPTSMIN FD_MOUNTS FD_DIR FD_INIT FD_PATH FD_ONERROR
exec chroot . "$init" "$@"
