# shellcheck shell=sh
#
# Helper for t-root.sh, not a test of its own. Runs in a new mount and PID
# namespace (unshare -m -p -f) and boots stst-init as PID 1 in a fake root
# file system:
#
#   root-boot.sh <results dir> <source tree> <shell> <cmdline> [<init args>...]
#
# The fake root is a tmpfs with the host's /usr, /bin, /lib ... bound in,
# so that remounting it read-only does not touch the host. The test init
# /testinit writes what it sees to /results.
#
# SPDX-License-Identifier: GPL-2.0-only

rbRes=$1
rbTop=$2
rbShell=$3
rbCmdline=$4
shift 4

# Never start the init of the host.
case " $rbCmdline " in
*" stst.init=/testinit "*) ;;
*)
	echo "root-boot.sh: stst.init=/testinit is missing" >&2
	exit 1
	;;
esac

mount --make-rprivate / || exit 1
# Next to the results, so that run.sh removes it.
rbRoot=$rbRes.root
mkdir "$rbRoot" || exit 1
mount -t tmpfs -o mode=0755 fakeroot "$rbRoot" || exit 1
for rbDir in bin sbin lib lib32 lib64 libx32 usr; do
	if [ -L "/$rbDir" ]; then
		ln -s "$(readlink "/$rbDir")" "$rbRoot/$rbDir"
	elif [ -d "/$rbDir" ]; then
		mkdir "$rbRoot/$rbDir" && mount --bind "/$rbDir" "$rbRoot/$rbDir" || exit 1
	fi
done
mkdir -p "$rbRoot/proc" "$rbRoot/dev" "$rbRoot/etc" "$rbRoot/tmp" \
	"$rbRoot/results" "$rbRoot/src" "$rbRoot/stst/sbin" || exit 1
mount --rbind /dev "$rbRoot/dev" &&
	mount --bind "$rbRes" "$rbRoot/results" &&
	mount --bind "$rbTop" "$rbRoot/src" || exit 1
ln -s /src/sbin/stst "$rbRoot/stst/sbin/stst-init"
printf '%s\n' "$rbCmdline" >"$rbRoot/cmdline"
cat >"$rbRoot/testinit" <<'INIT'
#!/bin/sh
[ -r /proc/self/mountinfo ] || mount -t proc proc /proc
cat /proc/self/mountinfo >/results/mountinfo
printf '%s\n' "$*" >/results/args
cat /run/stst/root/stack >/results/record 2>/dev/null
echo new >/written 2>/dev/null && echo yes >/results/written
ls -a /.stst-mnt >/results/stst-mnt 2>/dev/null
[ -e /.stst-mnt/lower/written ] && echo yes >/results/lower-written
/src/sbin/stst info / >/results/info 2>&1
echo done >/results/done
INIT
chmod 0755 "$rbRoot/testinit"

# shellcheck disable=SC2086
exec chroot "$rbRoot" /usr/bin/env STST_CMDLINE_FILE=/cmdline \
	STST_LIBDIR=/src/lib/stst STST_FUNCTIONS=none \
	$rbShell /stst/sbin/stst-init "$@"
