# shellcheck shell=sh
#
# Helper for t-root.sh, not a test of its own. Runs in a new mount and PID
# namespace (unshare -m -p -f) and boots stst-init as PID 1 in a fake root
# file system:
#
#   root-boot.sh <results dir> <fake root> <source tree> <shell> <cmdline> [<init args>...]
#
# The fake root is a tmpfs that the test mounted; it keeps its content from
# boot to boot. The host's /usr, /bin, /lib ... are bound in inside the
# namespace only. "ro" on the command line mounts the fake root read-only
# before the boot, like the kernel would. The test init /testinit writes
# what it sees to /results and then runs /results/script, if there is one.
# STST_FAULT and STST_FAULT_FAIL are passed on. With RB_NO_RSYNC, the
# rsync of the host is hidden.
#
# SPDX-License-Identifier: GPL-2.0-only

rbRes=$1
rbRoot=$2
rbTop=$3
rbShell=$4
rbCmdline=$5
shift 5

# Never start the init of the host.
case " $rbCmdline " in
*" stst.init=/testinit "*) ;;
*)
	echo "root-boot.sh: stst.init=/testinit is missing" >&2
	exit 1
	;;
esac

mount --make-rprivate / || exit 1
# A previous boot may have left the fake root read-only.
mount -o remount,rw "$rbRoot" || exit 1
for rbDir in bin sbin lib lib32 lib64 libx32 usr; do
	if [ -L "/$rbDir" ]; then
		[ -L "$rbRoot/$rbDir" ] || ln -s "$(readlink "/$rbDir")" "$rbRoot/$rbDir"
	elif [ -d "/$rbDir" ]; then
		mkdir -p "$rbRoot/$rbDir" && mount --bind "/$rbDir" "$rbRoot/$rbDir" || exit 1
	fi
done
mkdir -p "$rbRoot/proc" "$rbRoot/dev" "$rbRoot/etc" "$rbRoot/tmp" \
	"$rbRoot/results" "$rbRoot/src" "$rbRoot/stst/sbin" || exit 1
# Debian and Ubuntu link awk and others through /etc/alternatives.
if [ -d /etc/alternatives ]; then
	mkdir -p "$rbRoot/etc/alternatives" &&
		mount --bind /etc/alternatives "$rbRoot/etc/alternatives" || exit 1
fi
if [ -n "${RB_NO_RSYNC:-}" ]; then
	mount --bind /dev/null "$rbRoot$(readlink -f "$(command -v rsync)")" || exit 1
fi
mount --rbind /dev "$rbRoot/dev" &&
	mount --bind "$rbRes" "$rbRoot/results" &&
	mount --bind "$rbTop" "$rbRoot/src" || exit 1
ln -sf /src/sbin/stst "$rbRoot/stst/sbin/stst-init"
printf '%s\n' "$rbCmdline" >"$rbRoot/cmdline"
cat >"$rbRoot/testinit" <<'INIT'
#!/bin/sh
[ -r /proc/self/mountinfo ] || mount -t proc proc /proc
cat /proc/self/mountinfo >/results/mountinfo
printf '%s\n' "$*" >/results/args
cat /run/stst/root/stack >/results/record 2>/dev/null
echo new >/written 2>/dev/null && echo yes >/results/written && rm -f /written
ls -a /.stst-mnt >/results/stst-mnt 2>/dev/null
[ -e /.stst-mnt/lower/written ] && echo yes >/results/lower-written
/src/sbin/stst info / >/results/info 2>&1
if [ -r /results/script ]; then
	. /results/script >/results/script.out 2>&1
fi
echo done >/results/done
INIT
chmod 0755 "$rbRoot/testinit"

case " $rbCmdline " in
*" ro "*)
	mkdir -p "$rbRoot/.stst-mnt" && mount -o remount,ro "$rbRoot" || exit 1
	;;
esac

# shellcheck disable=SC2086
exec chroot "$rbRoot" /usr/bin/env STST_CMDLINE_FILE=/cmdline \
	STST_LIBDIR=/src/lib/stst STST_FUNCTIONS=none \
	STST_FAULT="${STST_FAULT:-}" STST_FAULT_FAIL="${STST_FAULT_FAIL:-}" \
	$rbShell /stst/sbin/stst-init "$@"
