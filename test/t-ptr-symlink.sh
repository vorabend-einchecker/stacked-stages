# shellcheck shell=sh
# storePlugin and ptrPlugin are evaluated by the core.
# shellcheck disable=SC2034
#
# lib/stst/ptr/symlink.sh: set, get, delete, aborted pointer change.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore

storePlugin=squashfs
ptrPlugin=symlink
ptrStore=$(testTmpDir)

assertStatus 1 "get without pointer" ptrCall get "$ptrStore" current

ptrCall set "$ptrStore" current 00001
assertEq gen/00001.sqfs "$(readlink "$ptrStore/current")" "relative target"
assertEq 00001 "$(ptrCall get "$ptrStore" current)" "get after set"

ptrCall set "$ptrStore" current 00002
assertEq 00002 "$(ptrCall get "$ptrStore" current)" "get after change"

# A regular file is not a pointer.
: >"$ptrStore/valid"
assertStatus 1 "get on regular file" ptrCall get "$ptrStore" valid
rm -f "$ptrStore/valid"

# Abort between ln and mv: the old pointer stays, the rest is cleaned up.
assertStatus 99 "abort at ptrLink.current" \
	testWithFault ptrLink.current ptrCall set "$ptrStore" current 00003
assertEq 00002 "$(ptrCall get "$ptrStore" current)" "pointer after abort"
[ -L "$ptrStore/.current.tmp" ] || testFail "temporary symlink missing after abort"
ptrCall clean "$ptrStore"
[ -L "$ptrStore/.current.tmp" ] && testFail "clean does not remove the temporary symlink"

# Pointers to directory generations (later writable stores) need
# "mv -T"; without that option this part is skipped.
store_dirstore_caps() { echo writable; }
store_dirstore_genRel() { printf 'gen/%s\n' "$1"; }
ptrMvT=$(testTmpDir)
: >"$ptrMvT/a"
if mv -T "$ptrMvT/a" "$ptrMvT/b" 2>/dev/null; then
	ptrDirStore=$(testTmpDir)
	mkdir -p "$ptrDirStore/gen/00001" "$ptrDirStore/gen/00002"
	storePlugin=dirstore
	ptrCall set "$ptrDirStore" current 00001
	ptrCall set "$ptrDirStore" current 00002
	assertEq gen/00002 "$(readlink "$ptrDirStore/current")" \
		"change with directory target"
	[ -e "$ptrDirStore/gen/00001/current" ] &&
		testFail "symlink was moved into the old target"
	storePlugin=squashfs
else
	printf '  skipped: mv -T not available\n' >&2
fi

ptrCall del "$ptrStore" current
[ -L "$ptrStore/current" ] && testFail "del does not remove the pointer"
assertStatus 0 "del without pointer" ptrCall del "$ptrStore" current

testDone
