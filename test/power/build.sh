#!/bin/sh
# Power-loss test: build the parts of the virtual machine. Runs in Alpine
# as root (container or chroot):
#
#   build.sh <source tree> <output dir>
#
# Result: root/ (the root file system), vmlinuz, initrd.
#
# SPDX-License-Identifier: GPL-2.0-only
set -e
src=$1
out=$2
root=$out/root

mkdir -p "$root/etc/apk" "$out/kernel/etc/apk" "$out/ird/bin" "$out/ird/proc" \
	"$out/ird/dev" "$out/ird/sys" "$out/ird/mnt"
# pwApk <root> <package>...: scripts and triggers do not work everywhere
# with --root and are not needed.
pwApk() {
	local to
	to=$1
	shift
	cp -r /etc/apk/keys /etc/apk/repositories "$to/etc/apk/"
	apk --root "$to" --initdb --no-cache --no-scripts add "$@" >/dev/null
}
pwApk "$root" alpine-baselayout busybox rsync squashfs-tools f2fs-tools e2fsprogs
chroot "$root" /bin/busybox --install -s
pwApk "$out/kernel" linux-virt busybox-static busybox

# --- initrd: modules, mount, switch_root; nothing else ------------------
kver=$(ls "$out/kernel/lib/modules")
chroot "$out/kernel" /bin/busybox depmod "$kver"
cp "$out/kernel/boot/vmlinuz-virt" "$out/vmlinuz"
cp "$out/kernel/bin/busybox.static" "$out/ird/bin/busybox"
: >"$out/ird/modules"
dep=$out/kernel/lib/modules/$kver/modules.dep
for m in virtio_pci virtio_blk loop squashfs overlay ext4 f2fs; do
	# "module: dependencies", the last dependency has to be loaded first.
	for f in $(grep "/$m\.ko[.a-z]*:" "$dep" | tr -d : | tr ' ' '\n' | sed '1!G;h;$!d'); do
		grep -qx "/$f" "$out/ird/modules" && continue
		mkdir -p "$out/ird/${f%/*}"
		cp "$out/kernel/lib/modules/$kver/$f" "$out/ird/$f"
		echo "/$f" >>"$out/ird/modules"
	done
done
cat >"$out/ird/init" <<'INIT'
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev
while read -r f; do
	case $f in
	*.gz) zcat "$f" >/m.ko && insmod /m.ko ;;
	*) insmod "$f" ;;
	esac
done </modules
fs=$(sed 's/.*pwfs=\([a-z0-9]*\).*/\1/' /proc/cmdline)
mount -t "$fs" -o ro /dev/vda /mnt || echo "PW mount failed"
# Write back early, so that the disk changes during the fold and not only
# at its sync: the situation of a long fold on a slow medium.
if grep -q pwflush=1 /proc/cmdline; then
	echo 5 >/proc/sys/vm/dirty_writeback_centisecs
	echo 5 >/proc/sys/vm/dirty_expire_centisecs
	[ ! -e /sys/fs/f2fs/vda/cp_interval ] || echo 1 >/sys/fs/f2fs/vda/cp_interval
fi
mount --move /proc /mnt/proc
mount --move /sys /mnt/sys
mount --move /dev /mnt/dev
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
exec /bin/busybox switch_root /mnt /sbin/stst-init
INIT
chmod 0755 "$out/ird/init"
(cd "$out/ird" && find . | cpio -o -H newc 2>/dev/null | gzip -1 >"$out/initrd")

# --- stst and the workload ----------------------------------------------
cp -r "$src/lib/stst" "$root/usr/lib/stst"
install -m 0755 "$src/sbin/stst" "$root/sbin/stst"
ln -sf stst "$root/sbin/stst-init"
install -D -m 0755 "$src/openrc/stst-checkpoint.initd" "$root/etc/init.d/stst-checkpoint"
install -m 0755 "$src/openrc/stst-fsck.initd" "$root/etc/init.d/stst-fsck"
install -m 0755 "$src/test/power/init.sh" "$root/testinit"
mkdir -p "$root/.stst-mnt" "$root/data"
i=0
while [ $i -lt 60 ]; do
	d=$root/data/d$((i % 6))
	mkdir -p "$d"
	seq $i $((i * 40 + 5)) >"$d/f$i"
	i=$((i + 1))
done
# Many files that the change replaces, so that the fold takes a while.
mkdir "$root/data/many"
i=0
while [ $i -lt 500 ]; do
	seq $i $((i + 4000)) >"$root/data/many/f$i"
	i=$((i + 1))
done
