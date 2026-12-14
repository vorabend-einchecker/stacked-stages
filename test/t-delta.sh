# shellcheck shell=sh
#
# Deltas: checkpoint of a real OverlayFS upper as squashfs, fold into a
# copy of the lower tree. The folded tree must equal the view OverlayFS
# shows with the delta as layer over the old tree, also when the fold is
# repeated and after a crash in the middle of it.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore
# shellcheck source=../lib/stst/delta.sh
. "$STST_LIBDIR/delta.sh"

testRequireRoot
testRequire mksquashfs getfattr setfattr mkfifo mknod
dlDir=$(testTmpDir)
mount -t tmpfs dltest "$dlDir" || exit 1
cd "$dlDir" || exit 1
mkdir lower1 lower2 up work merged dmnt view tmp1 tmp2

# dlLower <dir>: the old tree.
dlLower() {
	mkdir -p "$1/d/sub" "$1/keep" "$1/gonedir/x" "$1/d2f" "$1/a b"
	echo old >"$1/d/old"
	echo old >"$1/d/sub/deep"
	echo keep >"$1/keep/f"
	echo keep2 >"$1/keep/g"
	echo gone >"$1/gone"
	echo x >"$1/gonedir/x/y"
	echo f2d >"$1/f2d"
	echo in >"$1/d2f/in"
	echo space >"$1/a b/c d"
	ln -s keep/f "$1/link"
	touch -d '2020-01-01 00:00:00' "$1/keep/g" "$1/keep"
}
dlLower lower1
dlLower lower2

if ! mount -t tmpfs dlupper up || ! mkdir up/u up/w; then
	testFail "upper tmpfs"
fi
mount -t overlay -o lowerdir=lower1,upperdir=up/u,workdir=up/w,redirect_dir=off,metacopy=off,index=off \
	dlov merged || testFail "overlay"

# Changes of every kind.
(
	cd merged || exit 1
	echo new >new
	echo changed >keep/f
	rm gone
	rm -r gonedir
	rm -r d && mkdir d && echo fresh >d/fresh
	rm f2d && mkdir f2d && echo now-dir >f2d/inside
	rm -r d2f && echo now-file >d2f
	rm link && ln -s keep/g link
	ln -s new newlink
	echo hard >h1 && ln h1 h2
	mkfifo fifo
	mknod chardev c 1 3
	echo suid >suid && chmod 4755 suid
	echo owned >owned && chown 1:2 owned
	setfattr -n trusted.stst.test -v 42 keep/f
	setfattr -n trusted.stst.test -v dir keep
	echo more >"a b/e f"
	touch -d '2021-02-03 04:05:06' new
) || testFail "changes in the overlay"
umount merged

deltaBuild up/u delta.sqfs || testFail "deltaBuild"
mount -t squashfs -o loop,ro delta.sqfs dmnt || testFail "mount delta"
mount -t overlay -o lowerdir=dmnt:lower2 dlview view || testFail "view with delta"

# dlList <dir>: everything that counts, one line per entry.
dlList() {
	(
		cd "$1" || exit 1
		find . -mindepth 1 | LC_ALL=C sort | while IFS= read -r p; do
			if [ -L "$p" ]; then
				printf '%s L %s %s\n' "$p" "$(stat -c %u:%g "$p")" "$(readlink "$p")"
				continue
			fi
			t=$(stat -c %F "$p")
			x=$(getfattr -d -h -m - "$p" 2>/dev/null | grep -v '^#' | grep -v '^trusted\.overlay\.' | grep . | tr '\n' ' ')
			case $t in
			directory) c=- ;;
			"regular file" | "regular empty file") c=$(cksum <"$p") ;;
			*) c=$(stat -c %t:%T "$p") ;;
			esac
			printf '%s %s %s %s %s [%s]\n' "$p" "$t" "$(stat -c %a:%u:%g "$p")" \
				"$(stat -c %Y "$p")" "$c" "$x"
		done
	)
}
dlList view >expected
umount view

assertStatus 0 "fold" deltaApply "$dlDir/dmnt" "$dlDir/lower2" "$dlDir/tmp2"
dlList lower2 >folded
if ! cmp -s expected folded; then
	testFail "folded tree differs from the OverlayFS view"
	diff expected folded >&2
fi
assertEq 2 "$(stat -c %h lower2/h1)" "hard link kept"
assertEq '' "$(ls -A tmp2)" "temporary directory empty"

assertStatus 0 "fold again" deltaApply "$dlDir/dmnt" "$dlDir/lower2" "$dlDir/tmp2"
dlList lower2 >folded
cmp -s expected folded || testFail "second fold changes the result"

# Crash in the middle of a fold, then the fold from the start.
# shellcheck disable=SC2086
assertStatus 99 "crash during the fold" env STST_FAULT=foldEntry STST_LIBDIR="$STST_LIBDIR" STST_FUNCTIONS=none $STST_SHELL -c \
	". '$STST_LIBDIR/core.sh'; coreMsgInit; . '$STST_LIBDIR/delta.sh'; deltaApply '$dlDir/dmnt' '$dlDir/lower1' '$dlDir/tmp1'"
dlList lower1 >crashed
cmp -s expected crashed && testFail "crash did not happen in the middle"
rm -rf tmp1/*
assertStatus 0 "fold after the crash" deltaApply "$dlDir/dmnt" "$dlDir/lower1" "$dlDir/tmp1"
dlList lower1 >folded
if ! cmp -s expected folded; then
	testFail "fold after a crash differs from the OverlayFS view"
	diff expected folded >&2
fi

# A failing fold reports it.
STST_FAULT_FAIL=foldEntry
assertStatus 1 "failing fold" deltaApply "$dlDir/dmnt" "$dlDir/lower1" "$dlDir/tmp1"
unset STST_FAULT_FAIL

# Excluded names stay out of the delta.
mkdir -p ex/.stst-mnt/lower ex/.stst-commit-always ex/etc
deltaBuild ex ex.sqfs .stst-mnt || testFail "deltaBuild with excludes"
assertEq '.stst-commit-always etc' "$(unsquashfs -l ex.sqfs | sed -n 's|^squashfs-root/\([^/]*\)$|\1|p' | sort | tr '\n' ' ' | sed 's/ $//')" \
	"excluded names"

cd /
umount "$dlDir/dmnt" "$dlDir/up" 2>/dev/null
umount "$dlDir" 2>/dev/null
testDone
