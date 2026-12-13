# shellcheck shell=sh
# Variables such as STST_KEEP, storePlugin and ptrPlugin are evaluated by
# the core.
# shellcheck disable=SC2034
#
# Commit transaction, validation and gc in the core, with store
# "squashfs" and pointer "symlink". The merged view is a plain directory
# here; root is not needed.
#
# Crash matrix: for every fault injection point of the commit, check that
# afterwards current points to a sealed generation with the expected
# content, that gc cleans up and that the next commit succeeds
# (doc/design.rst, section "Absturzanalyse").
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs
testLoadCore

storePlugin=squashfs
ptrPlugin=symlink
commitView=$(testTmpDir)

# commitFresh: empty store at a new path.
commitFresh() {
	stackStore=$(testTmpDir)/store
	mkdir -p "$stackStore"
}

# commitWith <content> [<command>...]: fill the view, then commit.
commitWith() {
	echo "$1" >"$commitView/file"
	shift
	"$@" coreCommit "$commitView" >/dev/null 2>&1
}

# commitTmpCount: number of temporary pointer symlinks in the store.
commitTmpCount() {
	commitN=0
	for commitF in "$stackStore"/.*.tmp; do
		[ -L "$commitF" ] && commitN=$((commitN + 1))
	done
	echo "$commitN"
}

# commitState: generations, working names and pointers on one line.
commitState() {
	printf 'gen=%s part=%s cur=%s prev=%s valid=%s tmp=%s' \
		"$(storeCall genList | tr '\n' ' ')" \
		"$(storeCall genParts | tr '\n' ' ')" \
		"$(corePtrGet current)" \
		"$(corePtrGet previous)" \
		"$(corePtrGet valid)" \
		"$(commitTmpCount)"
}

# --- Normal operation with defaults (keep=1, validate=build, gc=auto) -

commitFresh
assertStatus 0 "first commit" commitWith A
assertEq "gen=00001  part= cur=00001 prev= valid=00001 tmp=0" \
	"$(commitState)" "after first commit"
assertEq A "$(testGenCat 00001 file)" "content of generation 1"

assertStatus 0 "second commit" commitWith B
assertEq "gen=00002  part= cur=00002 prev= valid=00002 tmp=0" \
	"$(commitState)" "keep=1 discards the previous generation"
assertEq B "$(testGenCat 00002 file)" "content of generation 2"

# --- keep=2 keeps previous ---------------------------------------------

commitFresh
STST_KEEP=2
commitWith A
commitWith B
commitWith C
assertEq "gen=00002 00003  part= cur=00003 prev=00002 valid=00003 tmp=0" \
	"$(commitState)" "keep=2"
unset STST_KEEP

# --- validate=manual: valid and its generation stay --------------------

commitFresh
commitWith A
STST_VALIDATE=manual
commitWith B
assertEq "gen=00001 00002  part= cur=00002 prev=00001 valid=00001 tmp=0" \
	"$(commitState)" "validate=manual keeps the validated generation"
coreValidate >/dev/null 2>&1
assertEq "gen=00002  part= cur=00002 prev= valid=00002 tmp=0" \
	"$(commitState)" "coreValidate releases the old generation"
unset STST_VALIDATE

# --- gc=manual: nothing is removed automatically -----------------------

commitFresh
STST_GC=manual
commitWith A
commitWith B
assertEq "gen=00001 00002  part= cur=00002 prev=00001 valid=00002 tmp=0" \
	"$(commitState)" "gc=manual"
coreGc >/dev/null 2>&1
assertEq "gen=00002  part= cur=00002 prev= valid=00002 tmp=0" \
	"$(commitState)" "manual gc"
unset STST_GC

# --- gc without resolvable current removes working names only ---------

commitFresh
commitWith A
rm -f "$stackStore/current"
: >"$stackStore/gen/00005.sqfs.part"
coreGc >/dev/null 2>&1
assertEq "gen=00001  part= cur= prev= valid=00001 tmp=0" \
	"$(commitState)" "gc without current"

# --- A failed build leaves the state unchanged -------------------------

commitFresh
commitWith A
assertStatus 1 "commit without view" coreCommit "$commitView/doesnotexist"
assertEq "gen=00001  part= cur=00001 prev= valid=00001 tmp=0" \
	"$(commitState)" "after failed build"

# --- Progress ----------------------------------------------------------

commitFresh
echo P >"$commitView/file"
commitOut=$(STST_PROGRESS=on coreCommit "$commitView" 2>&1)
case $commitOut in
*'Building generation 00001:'*'100%'*'Building generation 00001 ...'*) ;;
*) testFail "progress=on: $commitOut" ;;
esac
commitOut=$(STST_PROGRESS=off coreCommit "$commitView" 2>&1)
case $commitOut in
*'%'*) testFail "progress=off shows progress: $commitOut" ;;
esac
# auto: no terminal here, so no progress.
commitOut=$(coreCommit "$commitView" 2>&1)
case $commitOut in
*'%'*) testFail "progress=auto without terminal shows progress: $commitOut" ;;
esac

# --- Crash matrix ------------------------------------------------------
#
# <step>:<expected content of current after the abort>

for commitCase in \
	genBuild:A commitBuilt:A genSync:A genRename:A commitSealed:A \
	ptrLink.previous:A commitPrevious:A ptrLink.current:A \
	commitCurrent:B ptrLink.valid:B commitValid:B; do
	commitStep=${commitCase%%:*}
	commitExpect=${commitCase#*:}

	commitFresh
	commitWith A
	assertStatus 99 "$commitStep: abort" \
		commitWith B testWithFault "$commitStep"

	commitCur=$(corePtrGet current) ||
		testFail "$commitStep: current not resolvable"
	assertEq "$commitExpect" "$(testGenCat "$commitCur" file)" \
		"$commitStep: content of current"
	corePtrGet valid >/dev/null ||
		testFail "$commitStep: valid not resolvable"

	# Cleanup and the next commit lead back to the normal state.
	assertStatus 0 "$commitStep: gc" coreGc
	assertStatus 0 "$commitStep: next commit" commitWith C
	commitCur=$(corePtrGet current)
	assertEq C "$(testGenCat "$commitCur" file)" \
		"$commitStep: content after another commit"
	assertEq "gen=$commitCur  part= cur=$commitCur prev= valid=$commitCur tmp=0" \
		"$(commitState)" "$commitStep: final state"
done

testDone
