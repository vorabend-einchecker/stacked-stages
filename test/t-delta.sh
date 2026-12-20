# shellcheck shell=sh
#
# Deltas: checkpoint of a real OverlayFS upper as squashfs, fold into the
# lower tree with rsync while the view (delta over the tree) is mounted,
# as stst-init does. The folded tree must equal the view as it was before
# the fold, the view must stay valid during the fold, and a repeated fold
# and a fold after a partial one must give the same result.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore
# shellcheck source=../lib/stst/delta.sh
. "$STST_LIBDIR/delta.sh"

testRequireRoot
testRequire mksquashfs rsync getfattr setfattr mkfifo mknod
dlDir=$(testTmpDir)
mount -t tmpfs dltest "$dlDir" || exit 1
cd "$dlDir" || exit 1
mkdir lower1 lower2 up work merged dmnt view view1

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
# A copy: created separately, the times could differ by a second.
rmdir lower2 && cp -a lower1 lower2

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
	# Same size and time, other content.
	echo KEEP2 >keep/g
	touch -d '2020-01-01 00:00:00' keep/g
) || testFail "changes in the overlay"
umount merged

deltaBuild up/u delta.sqfs || testFail "deltaBuild"
mount -t squashfs -o loop,ro delta.sqfs dmnt || testFail "mount delta"
mount -t overlay -o lowerdir=dmnt:lower2 dlview view || testFail "view with delta"

# dlList <dir>: everything that counts, one line per entry.
dlList() {
	(
		cd "$1" || exit 1
		find . -mindepth 1 ! -path './.stst-*' ! -name '*new?line' | LC_ALL=C sort | while IFS= read -r p; do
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

# The fold as stst-init does it: the view stays mounted, rsync writes into
# the tree below it.
mkdir lower2/.stst-tmp
assertStatus 0 "fold" deltaFold "$dlDir/view" "$dlDir/lower2" "$dlDir/lower2/.stst-tmp"
assertEq keep2 "$(cat lower2/keep/g)" "first pass: same size and time"
assertStatus 0 "fold, second pass" deltaFoldFiles "$dlDir/view" "$dlDir/lower2" "$dlDir/lower2/.stst-tmp" \
	"$dlDir/view" "$dlDir/dmnt"
dlList lower2 >folded
if ! cmp -s expected folded; then
	testFail "folded tree differs from the OverlayFS view"
	diff expected folded >&2
fi
dlList view >after
cmp -s expected after || testFail "the view changed during the fold"
assertEq 2 "$(stat -c %h lower2/h1)" "hard link kept"
assertEq '' "$(ls -A lower2/.stst-tmp)" "temporary directory empty"

assertStatus 0 "fold again" deltaFold "$dlDir/view" "$dlDir/lower2" "$dlDir/lower2/.stst-tmp"
dlList lower2 >folded
cmp -s expected folded || testFail "second fold changes the result"
umount view

# A partial fold (as after a crash), then the complete one.
mount -t overlay -o ro,lowerdir=dmnt:lower1 dlview1 view1 || testFail "view over lower1"
mkdir lower1/.stst-tmp
assertStatus 0 "partial fold" deltaFold "$dlDir/view1" "$dlDir/lower1" "$dlDir/lower1/.stst-tmp" \
	--exclude=/keep --exclude=/d
dlList lower1 >partial
cmp -s expected partial && testFail "partial fold was complete"
assertStatus 0 "fold after the partial one" deltaFold "$dlDir/view1" "$dlDir/lower1" "$dlDir/lower1/.stst-tmp"
assertStatus 0 "second pass after the partial one" deltaFoldFiles "$dlDir/view1" "$dlDir/lower1" "$dlDir/lower1/.stst-tmp" \
	"$dlDir/view1" "$dlDir/dmnt"
dlList lower1 >folded
if ! cmp -s expected folded; then
	testFail "fold after a partial one differs from the OverlayFS view"
	diff expected folded >&2
fi
umount view1

# Two deltas: what the later one removes or replaces by another type is
# missing in the view, and the second pass must not fail or restore it.
mkdir -p t3/.stst-tmp t3/dir d1/dir d1/gone d1/link d2/target view3
echo 1111 >t3/same
echo 2222 >d1/same
touch -d '2020-01-01 00:00:00' t3/same d1/same
echo x >d1/dir/file
echo x >d1/gone/file
echo x >"d1/a  \\b'\$c"
printf 'd1/new\nline' | xargs -0 touch
echo now-file >d2/dir
echo x >d1/link/file
echo target >d2/target/file
ln -s target d2/link
ln -s same d2/file2link
echo x >d1/file2link
mknod d2/gone c 0 0
mount -t overlay -o ro,lowerdir=d2:d1:t3 dlview3 view3 || testFail "view with two deltas"
assertStatus 0 "two deltas" deltaFold "$dlDir/view3" "$dlDir/t3" "$dlDir/t3/.stst-tmp"
assertStatus 0 "two deltas, second pass" deltaFoldFiles "$dlDir/view3" "$dlDir/t3" "$dlDir/t3/.stst-tmp" \
	"$dlDir/view3" "$dlDir/d1" "$dlDir/d2"
assertEq 2222 "$(cat t3/same)" "two deltas: same size and time"
dlList view3 >expected3
dlList t3 >folded3
cmp -s expected3 folded3 || testFail "two deltas: folded tree differs from the view"
# The list for the second pass, names with newlines and the like included.
assertEq "|a  \\b'\$c|new?line|same" "$(deltaFiles view3 d1 | tr '\n\0' '?\n' | LC_ALL=C sort | while IFS= read -r p; do printf '|%s' "$p"; done)" \
	"two deltas: files of the older one"
umount view3

# Excluded names stay out of the delta.
mkdir -p ex/.stst-mnt/lower ex/.stst-commit-always ex/etc
deltaBuild ex ex.sqfs .stst-mnt || testFail "deltaBuild with excludes"
assertEq '.stst-commit-always etc' "$(unsquashfs -l ex.sqfs | sed -n 's|^squashfs-root/\([^/]*\)$|\1|p' | sort | tr '\n' ' ' | sed 's/ $//')" \
	"excluded names"

cd /
umount "$dlDir/dmnt" 2>/dev/null
umount "$dlDir/up" 2>/dev/null
umount "$dlDir" 2>/dev/null
testDone
