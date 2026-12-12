# shellcheck shell=sh
# STST_* wertet stackSetup aus.
# shellcheck disable=SC2034
#
# lib/stst/stack.sh: Aufbau, Wiederholung, Commit mit Neuaufbau,
# Belegung, Aushängen mit und ohne Commit, Signaldateien, Notbetrieb.
# Braucht root, Loop-Devices, squashfs und overlay.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs fuser
testRequireRoot
testLoadCore

stBase=$(testTmpDir)
STST_NAME=t
STST_SOURCE=$stBase/store
STST_TARGET=$stBase/target
STST_STORE=squashfs
STST_RUN=$stBase/run
mkdir -p "$STST_SOURCE" "$STST_TARGET"

stackSetup || testFail "stackSetup"

# Erste Generation aus einem Verzeichnis (später "stst init").
stInit=$(testTmpDir)
echo A >"$stInit/datei"
coreCommit "$stInit" >/dev/null 2>&1 || testFail "erste Generation"

# stCount <typ>: Anzahl Mounts dieses Typs am Ziel.
stCount() {
	coreMountsAt "$STST_TARGET" | grep -c "^$1 "
}

stQuiet() {
	"$@" >/dev/null 2>&1
}

# --- Aufbau und Wiederholung -------------------------------------------

assertStatus 0 "Aufbau" stQuiet stackMount
assertEq A "$(cat "$STST_TARGET/datei")" "Inhalt nach Aufbau"
assertEq "overlay stst:t@00001" "$(coreTopMount "$STST_TARGET")" "Overlay-Quelle"
assertStatus 0 "wiederholter Aufbau" stQuiet stackMount
assertEq 1 "$(stCount squashfs)" "eine Generation nach Wiederholung"
assertEq 1 "$(stCount overlay)" "ein Overlay nach Wiederholung"

stOut=$(stackMount 2>&1)
case $stOut in
*'Generation 00001 (read-only)'*'[ ok ]'*) ;;
*) testFail "stufenweise Meldung fehlt: $stOut" ;;
esac

# --- Commit im Betrieb -------------------------------------------------

echo B >"$STST_TARGET/datei"
assertStatus 0 "Commit" stQuiet stackCommit
assertEq "overlay stst:t@00002" "$(coreTopMount "$STST_TARGET")" "Neuaufbau auf Generation 2"
assertEq B "$(cat "$STST_TARGET/datei")" "Inhalt nach Commit"
assertStatus 0 "Upper nach Commit leer" upperCall isEmpty
assertEq 00002 "$(storeCall genList)" "alte Generation verworfen"

assertStatus 0 "Commit ohne Änderungen" stQuiet stackCommit
assertEq 00002 "$(corePtrGet current)" "keine neue Generation ohne Änderungen"
assertStatus 0 "erzwungener Commit" stQuiet stackCommit force
assertEq 00003 "$(corePtrGet current)" "commit force"

# Belegter Stapel: Commit wird verweigert.
echo C >"$STST_TARGET/datei"
(cd "$STST_TARGET" && exec sleep 30) &
stPid=$!
sleep 1
assertStatus 1 "Commit bei Belegung" stQuiet stackCommit
assertEq 00003 "$(corePtrGet current)" "keine Generation bei Belegung"
kill "$stPid"
wait "$stPid" 2>/dev/null

# --- Aushängen und Signaldateien ---------------------------------------

STST_COMMIT=manual
assertStatus 0 "Aushängen ohne Commit" stQuiet stackUmount
assertEq 0 "$(coreMountsAt "$STST_TARGET" | wc -l | tr -d ' ')" "nichts mehr gemountet"
assertEq 00003 "$(corePtrGet current)" "commit=manual committet nicht"
stQuiet stackMount
assertEq B "$(cat "$STST_TARGET/datei")" "Änderung verworfen"

STST_COMMIT=shutdown
echo D >"$STST_TARGET/datei"
assertStatus 0 "Aushängen mit Commit" stQuiet stackUmount
assertEq 00004 "$(corePtrGet current)" "commit=shutdown"
stQuiet stackMount
assertEq D "$(cat "$STST_TARGET/datei")" "Inhalt nach Shutdown-Commit"

echo E >"$STST_TARGET/datei"
mkdir -p "$STST_RUN/t"
: >"$STST_RUN/t/nocommit"
stQuiet stackUmount
assertEq 00004 "$(corePtrGet current)" "nocommit unter /run"
[ -e "$STST_RUN/t/nocommit" ] && testFail "flüchtiges nocommit wird nicht verbraucht"

STST_COMMIT=manual
stQuiet stackMount
echo F >"$STST_TARGET/datei"
: >"$STST_SOURCE/commit-requested"
stQuiet stackUmount
assertEq 00005 "$(corePtrGet current)" "commit-requested"
[ -e "$STST_SOURCE/commit-requested" ] && testFail "commit-requested bleibt liegen"

STST_COMMIT=shutdown
stQuiet stackMount
echo G >"$STST_TARGET/datei"
: >"$STST_SOURCE/nocommit"
stQuiet stackUmount
assertEq 00005 "$(corePtrGet current)" "dauerhaftes nocommit"
rm -f "$STST_SOURCE/nocommit"
STST_COMMIT=manual

# --- Notbetrieb: Overlay scheitert -------------------------------------

STST_OVL_OPTS=gibtsnicht
assertStatus 0 "onerror=ro: Warnung" stQuiet stackMount
assertEq F "$(cat "$STST_TARGET/datei")" "Generation read-only sichtbar"
if (echo X >"$STST_TARGET/datei") 2>/dev/null; then
	testFail "Notbetrieb ist beschreibbar"
fi
STST_ONERROR=fail
assertStatus 1 "onerror=fail: Fehler" stQuiet stackMount
unset STST_OVL_OPTS STST_ONERROR
assertStatus 0 "Wiederholung nach Behebung" stQuiet stackMount
assertEq "overlay stst:t@00005" "$(coreTopMount "$STST_TARGET")" "Overlay nach Wiederholung"
stQuiet stackUmount

# --- Upper none --------------------------------------------------------

STST_UPPER=none
stackSetup
assertStatus 0 "Aufbau ohne Upper" stQuiet stackMount
assertEq squashfs "$(coreTopMount "$STST_TARGET" | cut -d' ' -f1)" "nur die Generation"
assertStatus 0 "Abbau ohne Upper" stQuiet stackUmount
STST_UPPER=tmpfs
stackSetup

# --- Fehlerfälle -------------------------------------------------------

mv "$STST_SOURCE/current" "$STST_SOURCE/current.weg"
assertStatus 1 "Aufbau ohne current" stQuiet stackMount
assertEq 0 "$(coreMountsAt "$STST_TARGET" | wc -l | tr -d ' ')" "ohne current nichts gemountet"
mv "$STST_SOURCE/current.weg" "$STST_SOURCE/current"

STST_SOURCE=$STST_TARGET/store
assertStatus 1 "Store im Stapel" stQuiet stackSetup
STST_SOURCE=$stBase/store
STST_TARGET=relativ
assertStatus 1 "relativer Pfad" stQuiet stackSetup

testDone
