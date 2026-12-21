# shellcheck shell=sh
#
# lib/stst/store/squashfs.sh: build, seal, list, remove.
# Needs mksquashfs and unsquashfs, but not root.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs
testLoadCore

# shellcheck disable=SC2034 # evaluated by the core
storePlugin=squashfs
stackStore=$(testTmpDir)/store
sqView=$(testTmpDir)
echo one >"$sqView/file"

assertEq "" "$(storeCall genList)" "empty store"
assertEq 00001 "$(coreGenNext)" "first id"

storeCall genBuild "$sqView" 00001 2>/dev/null
assertEq 00001 "$(storeCall genParts)" "working name after genBuild"
assertEq "" "$(storeCall genList)" "unsealed does not count"
assertEq 00002 "$(coreGenNext)" "working name occupies the id"

storeCall genSeal 00001 >/dev/null 2>&1
assertEq 00001 "$(storeCall genList)" "sealed"
assertEq "" "$(storeCall genParts)" "no working name left"
assertEq "$stackStore/gen/00001.sqfs" "$(storeCall genFile 00001)" "genFile"
assertEq "one" "$(testGenCat 00001 file)" "content"

# Sealing refuses an existing target.
storeCall genBuild "$sqView" 00001 2>/dev/null
assertStatus 1 "seal onto existing target" storeCall genSeal 00001
storeCall genRemovePart 00001
assertEq "" "$(storeCall genParts)" "genRemovePart"

# A broken image is rejected when sealing.
echo broken >"$stackStore/gen/00002.sqfs.part"
assertStatus 1 "seal of a broken image" storeCall genSeal 00002
assertEq 00001 "$(storeCall genList)" "broken image not sealed"

# The compressor is configurable.
STST_SQUASHFS_COMP=gzip storeCall genBuild "$sqView" 00003 2>/dev/null
storeCall genSeal 00003 >/dev/null 2>&1
case $(unsquashfs -s "$stackStore/gen/00003.sqfs" 2>/dev/null) in
*gzip*) ;;
*) testFail "STST_SQUASHFS_COMP=gzip is not used" ;;
esac

storeCall genRemove 00003
assertEq 00001 "$(storeCall genList)" "genRemove"

# Building from a non-directory fails.
assertStatus 1 "genBuild without view" storeCall genBuild "$sqView/doesnotexist" 00004

# mksquashfs fails, e.g. killed (OOM): one second try with less memory. The replacement
# in $sqBin fails as told by $sqFail, for as many calls as $sqTimes says.
sqBin=$(testTmpDir)
sqReal=$(command -v mksquashfs)
cat >"$sqBin/mksquashfs" <<EOT
#!/bin/sh
[ "\$1" != -help-all ] || exec "$sqReal" "\$@"
echo "\$*" >>"$sqBin/calls"
if [ "\$(wc -l <"$sqBin/calls")" -le "\$(cat "$sqBin/times")" ]; then
	echo partial >"\$2"
	\$(cat "$sqBin/fail")
fi
exec "$sqReal" "\$@"
EOT
chmod +x "$sqBin/mksquashfs"

# sqTry <times> <failure>: build generation 00009, print the exit code and
# the number of calls
sqTry() {
	printf '%s\n' "$1" >"$sqBin/times"
	printf '%s\n' "$2" >"$sqBin/fail"
	: >"$sqBin/calls"
	(
		PATH=$sqBin:$PATH
		storeCall genBuild "$sqView" 00009
	) >/dev/null 2>&1
	echo "$? $(wc -l <"$sqBin/calls" | tr -d ' ')"
}
# shellcheck disable=SC2016 # evaluated by the script
printf '#!/bin/sh\nkill -KILL $PPID\nsleep 5\n' >"$sqBin/killparent"
chmod +x "$sqBin/killparent"
sqKill=$sqBin/killparent
assertEq "0 2" "$(sqTry 1 "$sqKill")" "killed once: second try"
grep -q -e '-processors 1 .*-mem 16M' "$sqBin/calls" || testFail "second try without less memory"
head -n 1 "$sqBin/calls" | grep -q -e '-mem' && testFail "first try with less memory"
storeCall genSeal 00009 >/dev/null 2>&1 || testFail "image of the second try"
assertEq "one" "$(testGenCat 00009 file)" "content of the second try"
storeCall genRemove 00009
assertEq "1 2" "$(sqTry 2 "$sqKill")" "killed twice: no third try"
assertEq "0 2" "$(sqTry 1 'exit 1')" "failed: second try"
assertEq "1 2" "$(sqTry 2 'exit 1')" "failed twice: no third try"
assertEq "1 1" "$(sqTry 1 'exit 130')" "interrupted: no second try"
storeCall genRemovePart 00009

testDone
