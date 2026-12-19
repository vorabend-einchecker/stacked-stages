# shellcheck shell=sh
#
# stst - fsck plugin "f2fs"
#
# fsck.f2fs refuses a mounted file system, also a read-only one, unless it
# is forced to a complete check (-f); -p then ends with code 8. And after a
# repair of a mounted file system it reports 1, not 3 (reboot needed),
# although the kernel still has the old data. So the file system is
# unmounted for the check; then both are no problem. Contract: default.sh.
#
# -p checks only if the kernel or the last run has noted an error in the
# file system, -f always and completely. Both repair without questions.
#
# The exit codes 0, 1, 4, 8 and 16 have their usual meaning (f2fs-tools
# 1.16). fsck.f2fs may end with 255 on internal errors: nothing is known
# about the file system then, like 8.
#
# SPDX-License-Identifier: GPL-2.0-only

fsck_f2fs_caps() {
	echo detached
}

fsck_f2fs_command() {
	case $2 in
	force) echo 'fsck.f2fs -f' ;;
	*) echo 'fsck.f2fs -p' ;;
	esac
}

fsck_f2fs_result() {
	case $1 in
	255) echo 8 ;;
	*) printf '%s\n' "$1" ;;
	esac
}
