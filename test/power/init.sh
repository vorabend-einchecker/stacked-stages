#!/bin/sh
# Power-loss test: the init of the virtual machine, started by stst-init.
# The kernel command line says what to do (pwdo=):
#
#   change   change the system, take a checkpoint, power off
#   verify   report the state, power off
#   request  create /forcefsck, shut down without a commit, power off
#
# Everything for the test driver goes to the console with the prefix "PW ".
#
# SPDX-License-Identifier: GPL-2.0-only
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
exec >/dev/console 2>&1

# pwHash <tree> <list>: content, type, mode and link target of all entries.
pwHash() {
	(
		cd "$1" || exit 1
		pwFind() {
			find . -xdev \( -path './.stst-*' -o -path ./proc -o -path ./sys \
				-o -path ./dev -o -path ./run -o -path ./tmp \) -prune -o "$@"
		}
		pwFind -exec stat -c '%a %F %N' {} +
		pwFind -type f -exec sha256sum {} +
	) | sort >"$2"
	sha256sum <"$2" | cut -c1-16
}

# The changes of a typical update: programs and libraries that stst-init
# itself needs are replaced, too.
pwChange() {
	local f
	for f in /bin/busybox /lib/ld-musl-*.so.1 /usr/bin/rsync /usr/bin/mksquashfs \
		/usr/lib/stst/*.sh /sbin/stst; do
		cp "$f" /tmp/new && printf '\n# updated\n' >>/tmp/new &&
			chmod 0755 /tmp/new && cp /tmp/new "$f.new" && mv "$f.new" "$f"
	done
	for f in /data/d0/*; do echo changed >>"$f"; done
	for f in /data/many/*; do echo changed >>"$f"; done
	rm -rf /data/d1
	rm -rf /data/d2 && mkdir /data/d2 && echo fresh >/data/d2/fresh
	rm -rf /data/d3 && echo file >/data/d3
	seq 1 60000 >/data/big
	mkdir -p /data/new/deep && seq 1 300 >/data/new/deep/x
	ln -s ../d4 /data/new/link
	rm /tmp/new
}

# pwService <service>: run start of one of the services, as at shutdown.
pwService() {
	RC_SVCNAME=$1 RC_GOINGDOWN=YES sh -c '
		yesno() { [ "$1" = YES ]; }
		. "/etc/init.d/$RC_SVCNAME"
		start'
}

mode=$(sed 's/.*pwdo=\([a-z]*\).*/\1/' /proc/cmdline)
echo "PW init $mode"
grep -q ' / overlay ' /proc/mounts && echo "PW stack yes" || echo "PW stack no"
[ -d /run ] && mkdir -p /run/pw
echo "PW fsck $(cat /run/stst/root/fsck)"
pwService stst-fsck
echo "PW service $?"
[ -e /forcefsck ] && echo "PW forcefsck stack"
[ -e /.stst-mnt/lower/forcefsck ] && echo "PW forcefsck lower"
rm -f /forcefsck # like the service root of OpenRC
echo "PW links $(stat -c %h /data/d4/f4)"
case $mode in
change)
	echo "PW before $(pwHash / /run/pw/a)"
	pwChange
	echo "PW after $(pwHash / /run/pw/b)"
	echo "PW checkpoint start"
	pwService stst-checkpoint
	echo "PW checkpoint $?"
	;;
request)
	: >/forcefsck
	pwService stst-checkpoint
	echo "PW checkpoint $?"
	[ -e /.stst-mnt/lower/forcefsck ] && echo 'PW requested /.stst-mnt/lower/forcefsck'
	;;
verify)
	echo "PW visible $(pwHash / /run/pw/v)"
	echo "PW lower $(pwHash /.stst-mnt/lower /run/pw/l)"
	(cd /.stst-mnt/lower && ls -d .stst-delta* .stst-tmp 2>/dev/null) | sed 's/^/PW pending /'
	cmp -s /run/pw/v /run/pw/l || diff /run/pw/v /run/pw/l | head -6 | sed 's/^/PW diff /'
	;;
esac
echo "PW done"
poweroff -f
