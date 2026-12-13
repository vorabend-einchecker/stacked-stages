# shellcheck shell=sh
#
# lib/stst/core.sh: fault injection and plugin dispatcher.
#
# SPDX-License-Identifier: GPL-2.0-only

coreLibDir=$(testTmpDir)
cp "$TEST_TOPDIR/lib/stst/core.sh" "$TEST_TOPDIR/lib/stst/defaults.sh" "$coreLibDir/"
mkdir -p "$coreLibDir/store"

# Test plugin with two operations.
cat >"$coreLibDir/store/dummy.sh" <<'EOF'
store_dummy_caps() { echo image; }
store_dummy_genList() { printf '%s\n' "$@"; }
EOF

# Plugin without the mandatory function caps.
cat >"$coreLibDir/store/broken.sh" <<'EOF'
store_broken_genList() { :; }
EOF

# Evaluated by core.sh.
# shellcheck disable=SC2034
STST_LIBDIR=$coreLibDir
# shellcheck disable=SC2034
ststProg=stst-test
# shellcheck source=../lib/stst/core.sh
. "$coreLibDir/core.sh"

# --- faultPoint -------------------------------------------------------

assertStatus 0 "faultPoint without STST_FAULT" faultPoint genBuild
# shellcheck disable=SC2086
assertStatus 0 "faultPoint with another step" \
	env STST_LIBDIR="$coreLibDir" STST_FAULT=genSeal $STST_SHELL -c \
	'. "$0"; faultPoint genBuild' "$coreLibDir/core.sh"
# shellcheck disable=SC2086
assertStatus 99 "faultPoint with matching step" \
	env STST_LIBDIR="$coreLibDir" STST_FAULT=genBuild $STST_SHELL -c \
	'. "$0"; faultPoint genBuild' "$coreLibDir/core.sh"

# --- coreIsName -------------------------------------------------------

assertStatus 0 "name squashfs" coreIsName squashfs
assertStatus 0 "name genBuild" coreIsName genBuild
assertStatus 1 "empty name" coreIsName ''
assertStatus 1 "name with slash" coreIsName ../x
assertStatus 1 "name with underscore" coreIsName a_b
assertStatus 1 "name starting with a digit" coreIsName 1abc

# --- pluginCall -------------------------------------------------------

coreOut=$(pluginCall store dummy caps)
assertEq image "$coreOut" "pluginCall store dummy caps"

coreOut=$(pluginCall store dummy genList a b | tr '\n' ' ')
assertEq "a b " "$coreOut" "arguments are passed on"

storePlugin=dummy
coreOut=$(storeCall caps)
assertEq image "$coreOut" "storeCall caps"

assertStatus 1 "unknown operation" pluginCall store dummy genBuild
assertStatus 1 "missing plugin" pluginCall store missing caps
assertStatus 1 "plugin without caps" pluginCall store broken genList
assertStatus 1 "invalid plugin name" pluginCall store ../dummy caps

# shellcheck disable=SC2034 # evaluated by storeCall
storePlugin=
assertStatus 1 "storeCall without plugin" storeCall caps

testDone
