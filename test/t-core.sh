# shellcheck shell=sh
#
# lib/stst/core.sh: Fehlerinjektion und Plugin-Dispatcher.
#
# SPDX-License-Identifier: GPL-2.0-only

coreLibDir=$(testTmpDir)
cp "$TEST_TOPDIR/lib/stst/core.sh" "$coreLibDir/"
mkdir -p "$coreLibDir/store"

# Test-Plugin mit zwei Operationen.
cat >"$coreLibDir/store/dummy.sh" <<'EOF'
store_dummy_caps() { echo image; }
store_dummy_genList() { printf '%s\n' "$@"; }
EOF

# Plugin ohne Pflichtfunktion caps.
cat >"$coreLibDir/store/broken.sh" <<'EOF'
store_broken_genList() { :; }
EOF

# Werden von core.sh ausgewertet.
# shellcheck disable=SC2034
STST_LIBDIR=$coreLibDir
# shellcheck disable=SC2034
ststProg=stst-test
# shellcheck source=../lib/stst/core.sh
. "$coreLibDir/core.sh"

# --- faultPoint -------------------------------------------------------

assertStatus 0 "faultPoint ohne STST_FAULT" faultPoint genBuild
# shellcheck disable=SC2086
assertStatus 0 "faultPoint mit anderem Schritt" \
	env STST_FAULT=genSeal $STST_SHELL -c \
	'. "$0"; faultPoint genBuild' "$coreLibDir/core.sh"
# shellcheck disable=SC2086
assertStatus 99 "faultPoint mit passendem Schritt" \
	env STST_FAULT=genBuild $STST_SHELL -c \
	'. "$0"; faultPoint genBuild' "$coreLibDir/core.sh"

# --- coreIsName -------------------------------------------------------

assertStatus 0 "Name squashfs" coreIsName squashfs
assertStatus 0 "Name genBuild" coreIsName genBuild
assertStatus 1 "leerer Name" coreIsName ''
assertStatus 1 "Name mit Schrägstrich" coreIsName ../x
assertStatus 1 "Name mit Unterstrich" coreIsName a_b
assertStatus 1 "Name mit Ziffer vorn" coreIsName 1abc

# --- pluginCall -------------------------------------------------------

coreOut=$(pluginCall store dummy caps)
assertEq image "$coreOut" "pluginCall store dummy caps"

coreOut=$(pluginCall store dummy genList a b | tr '\n' ' ')
assertEq "a b " "$coreOut" "Argumente werden durchgereicht"

storePlugin=dummy
coreOut=$(storeCall caps)
assertEq image "$coreOut" "storeCall caps"

assertStatus 1 "unbekannte Operation" pluginCall store dummy genBuild
assertStatus 1 "fehlendes Plugin" pluginCall store fehlt caps
assertStatus 1 "Plugin ohne caps" pluginCall store broken genList
assertStatus 1 "ungültiger Plugin-Name" pluginCall store ../dummy caps

# shellcheck disable=SC2034 # wird von storeCall ausgewertet
storePlugin=
assertStatus 1 "storeCall ohne Plugin" storeCall caps

testDone
