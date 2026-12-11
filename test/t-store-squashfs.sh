# shellcheck shell=sh
#
# lib/stst/store/squashfs.sh: Bauen, Versiegeln, Auflisten, Entfernen.
# Braucht mksquashfs und unsquashfs, aber kein root.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs
testLoadCore

# shellcheck disable=SC2034 # vom Kern ausgewertet
storePlugin=squashfs
stackStore=$(testTmpDir)/store
sqView=$(testTmpDir)
echo eins >"$sqView/datei"

assertEq "" "$(storeCall genList)" "leerer Store"
assertEq 00001 "$(coreGenNext)" "erste Kennung"

storeCall genBuild "$sqView" 00001 2>/dev/null
assertEq 00001 "$(storeCall genParts)" "Arbeitsname nach genBuild"
assertEq "" "$(storeCall genList)" "unversiegelt zählt nicht"
assertEq 00002 "$(coreGenNext)" "Arbeitsname belegt die Kennung"

storeCall genSeal 00001 >/dev/null 2>&1
assertEq 00001 "$(storeCall genList)" "versiegelt"
assertEq "" "$(storeCall genParts)" "kein Arbeitsname mehr"
assertEq "$stackStore/gen/00001.sqfs" "$(storeCall genFile 00001)" "genFile"
assertEq "eins" "$(testGenCat 00001 datei)" "Inhalt"

# Versiegeln verweigert ein bereits vorhandenes Ziel.
storeCall genBuild "$sqView" 00001 2>/dev/null
assertStatus 1 "Seal auf vorhandenes Ziel" storeCall genSeal 00001
storeCall genRemovePart 00001
assertEq "" "$(storeCall genParts)" "genRemovePart"

# Kaputtes Image wird beim Versiegeln abgelehnt.
echo kaputt >"$stackStore/gen/00002.sqfs.part"
assertStatus 1 "Seal eines kaputten Images" storeCall genSeal 00002
assertEq 00001 "$(storeCall genList)" "kaputtes Image nicht versiegelt"

# Kompressor ist konfigurierbar.
STST_SQUASHFS_COMP=gzip storeCall genBuild "$sqView" 00003 2>/dev/null
storeCall genSeal 00003 >/dev/null 2>&1
case $(unsquashfs -s "$stackStore/gen/00003.sqfs" 2>/dev/null) in
*gzip*) ;;
*) testFail "STST_SQUASHFS_COMP=gzip wird nicht verwendet" ;;
esac

storeCall genRemove 00003
assertEq 00001 "$(storeCall genList)" "genRemove"

# Bau aus einem Nicht-Verzeichnis schlägt fehl.
assertStatus 1 "genBuild ohne Sicht" storeCall genBuild "$sqView/gibtsnicht" 00004

testDone
