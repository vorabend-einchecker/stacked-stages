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

testDone
