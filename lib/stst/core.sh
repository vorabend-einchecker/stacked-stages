# shellcheck shell=sh
#
# stst - Stacked Stages
# Core: messages, fault injection, plugin dispatcher, generations and
# transactions.
#
# SPDX-License-Identifier: GPL-2.0-only
#
# This file is sourced with "." and requires nothing but STST_LIBDIR (the
# directory of this file). It is POSIX sh plus "local" and runs under
# busybox ash and dash.

# shellcheck disable=SC2034 # used by sbin/stst
STST_VERSION='0.0.0-dev'

# All defaults live in defaults.sh.
# shellcheck source=defaults.sh
. "$STST_LIBDIR/defaults.sh"

# Name of the running frontend for messages; set by sbin/stst.
ststProg=${ststProg:-stst}

# Active plugin per kind; set by stackSetup.
storePlugin=${storePlugin:-}
upperPlugin=${upperPlugin:-}
ptrPlugin=${ptrPlugin:-}
busyPlugin=${busyPlugin:-}

# Description of the current stack; set by stackSetup.
stackName=${stackName:-}
stackStore=${stackStore:-}

coreLog() {
	printf '%s: %s\n' "$ststProg" "$*" >&2
}

coreDie() {
	coreLog "$*"
	exit 1
}

# --- Messages -----------------------------------------------------------
#
# The core reports every step like an OpenRC script, using ebegin/eend,
# einfo, ewarn, eerror, eindent and eoutdent. Under openrc-run these
# functions exist. Otherwise the OpenRC function library is sourced;
# STST_FUNCTIONS names it explicitly, "none" forces the plain fallback
# output (for tests).

# The fallback functions are defined only when this function runs.
# shellcheck disable=SC2317,SC2329
coreMsgFallback() {
	coreMsgIndent=
	ebegin() { printf '%s * %s ...\n' "$coreMsgIndent" "$*"; }
	eend() {
		local rc
		rc=${1:-0}
		shift
		if [ "$rc" -eq 0 ]; then
			printf '%s   [ ok ]\n' "$coreMsgIndent"
		else
			[ $# -gt 0 ] && printf '%s * %s\n' "$coreMsgIndent" "$*" >&2
			printf '%s   [ !! ]\n' "$coreMsgIndent"
		fi
		return "$rc"
	}
	ewend() { eend "$@"; }
	einfo() { printf '%s * %s\n' "$coreMsgIndent" "$*"; }
	ewarn() { printf '%s * %s\n' "$coreMsgIndent" "$*" >&2; }
	eerror() { printf '%s * %s\n' "$coreMsgIndent" "$*" >&2; }
	eindent() { coreMsgIndent="$coreMsgIndent  "; }
	eoutdent() { coreMsgIndent=${coreMsgIndent%  }; }
}

coreMsgInit() {
	local f
	if [ "${STST_FUNCTIONS:-}" = none ]; then
		coreMsgFallback
		return 0
	fi
	command -v ebegin >/dev/null 2>&1 && return 0
	for f in ${STST_FUNCTIONS:-} /usr/libexec/rc/sh/functions.sh \
		/lib/rc/sh/functions.sh /lib/gentoo/functions.sh; do
		[ -r "$f" ] || continue
		# Try it in a subshell first: a library that fails to load must
		# not take stst down with it.
		# shellcheck disable=SC1090
		if (. "$f" && command -v ebegin) >/dev/null 2>&1; then
			# shellcheck disable=SC1090
			. "$f"
			return 0
		fi
		coreLog "cannot use $f, using plain messages"
	done
	coreMsgFallback
}

# faultPoint <step>
#
# Fault injection for tests. If STST_FAULT equals <step>, the process
# aborts right here (exit code 99) without any cleanup. This turns every
# line of the crash analysis into a test case.
faultPoint() {
	if [ -n "${STST_FAULT:-}" ] && [ "$STST_FAULT" = "$1" ]; then
		coreLog "fault injected at '$1'"
		exit 99
	fi
}

# coreIsName <value>
#
# Succeeds if <value> is a valid plugin or operation name: not empty,
# letters and digits only, starting with a letter.
coreIsName() {
	case $1 in
	'' | [!a-zA-Z]* | *[!a-zA-Z0-9]*) return 1 ;;
	esac
	return 0
}

# --- List values --------------------------------------------------------
#
# List values separate their elements with "|" (doc/design.rst,
# "Listenwerte"). Each plugin converts a list for its tool; without a
# conversion of its own, "|" becomes a space.

# coreListWords <list>: elements separated by spaces (argument words).
coreListWords() {
	printf '%s\n' "$1" | tr '|' ' '
}

# coreListCommas <list>: elements separated by commas (mount options).
coreListCommas() {
	printf '%s\n' "$1" | tr '|' ','
}

# coreListMerge <default> <list>
#
# Merges two lists of key=value elements key by key, like mount merges
# its options: elements of <default> whose key is not in <list> come
# first, then all elements of <list>. An element without "=" is its own
# key.
coreListMerge() {
	local e k out
	out=
	for e in $(printf '%s\n' "$1" | tr '|' ' '); do
		k=${e%%=*}
		case "|$2|" in
		*"|$k="* | *"|$k|"*) continue ;;
		esac
		out=${out:+$out|}$e
	done
	for e in $(printf '%s\n' "$2" | tr '|' ' '); do
		out=${out:+$out|}$e
	done
	printf '%s\n' "$out"
}

# coreOptValue <option>
#
# Effective value of an option: keyed lists (upper.opts, ovl.opts) merged
# with their default; squashfs.opts as set (also empty) or the default;
# everything else as set or the default (defaults.sh).
coreOptValue() {
	local var def set val
	var=STST_$(printf '%s\n' "$1" | tr 'a-z.' 'A-Z_')
	eval "def=\${ststDef_$(printf '%s' "$1" | tr . _)-}"
	eval "set=\${$var+x} val=\${$var-}"
	case $1 in
	upper.opts | ovl.opts) coreListMerge "$def" "$val" ;;
	squashfs.opts)
		if [ -n "$set" ]; then
			printf '%s\n' "$val"
		else
			printf '%s\n' "$def"
		fi
		;;
	*) printf '%s\n' "${val:-$def}" ;;
	esac
}

# --- Plugins ------------------------------------------------------------

# pluginLoad <kind> <name>
#
# Sources lib/stst/<kind>/<name>.sh unless its functions are already
# known. The marker is the function <kind>_<name>_caps, which every plugin
# must provide.
pluginLoad() {
	coreIsName "$1" || coreDie "invalid plugin kind: '$1'"
	coreIsName "$2" || coreDie "invalid plugin name: '$2'"
	if command -v "$1_$2_caps" >/dev/null 2>&1; then
		return 0
	fi
	pluginFile=$STST_LIBDIR/$1/$2.sh
	[ -r "$pluginFile" ] || coreDie "plugin not found: $1/$2"
	# shellcheck disable=SC1090
	. "$pluginFile"
	command -v "$1_$2_caps" >/dev/null 2>&1 ||
		coreDie "plugin $1/$2 does not define $1_$2_caps"
}

# pluginCall <kind> <name> <operation> [<arguments>...]
#
# Calls <kind>_<name>_<operation> with the remaining arguments and returns
# its exit code.
pluginCall() {
	pluginLoad "$1" "$2"
	coreIsName "$3" || coreDie "invalid operation: '$3'"
	pluginFunc=$1_$2_$3
	command -v "$pluginFunc" >/dev/null 2>&1 ||
		coreDie "plugin $1/$2 does not support the operation '$3'"
	shift 3
	"$pluginFunc" "$@"
}

storeCall() {
	[ -n "$storePlugin" ] || coreDie "no store plugin set"
	pluginCall store "$storePlugin" "$@"
}

upperCall() {
	[ -n "$upperPlugin" ] || coreDie "no upper plugin set"
	pluginCall upper "$upperPlugin" "$@"
}

ptrCall() {
	[ -n "$ptrPlugin" ] || coreDie "no pointer plugin set"
	pluginCall ptr "$ptrPlugin" "$@"
}

busyCall() {
	[ -n "$busyPlugin" ] || coreDie "no busy plugin set"
	pluginCall busy "$busyPlugin" "$@"
}

# --- Generation ids -----------------------------------------------------
#
# Generations have five-digit decimal ids (00043). Leading zeros are
# stripped for arithmetic, because shells read "010" as an octal number.

# coreGenIsId <value>: is it a five-digit generation id?
coreGenIsId() {
	case $1 in
	[0-9][0-9][0-9][0-9][0-9]) return 0 ;;
	esac
	return 1
}

# coreGenNum <id>: print the numeric value without leading zeros.
coreGenNum() {
	local n
	n=${1#"${1%%[!0]*}"}
	printf '%s\n' "${n:-0}"
}

# coreGenId <number>: print the five-digit id.
coreGenId() {
	printf '%05d\n' "$(coreGenNum "$1")"
}

# coreGenNext: next free id (largest existing + 1); unsealed generations
# count as well.
coreGenNext() {
	local max g n
	max=0
	for g in $(storeCall genList) $(storeCall genParts); do
		n=$(coreGenNum "$g")
		[ "$n" -gt "$max" ] && max=$n
	done
	coreGenId $((max + 1))
}

# corePtrGet <name>: print the target of a pointer, but only if it is a
# sealed generation. Otherwise exit code 1 and no output.
corePtrGet() {
	local g s
	g=$(ptrCall get "$stackStore" "$1") || return 1
	coreGenIsId "$g" || return 1
	for s in $(storeCall genList); do
		if [ "$s" = "$g" ]; then
			printf '%s\n' "$g"
			return 0
		fi
	done
	return 1
}

# --- Transactions -------------------------------------------------------

# coreProgressWanted: show the progress of long running steps?
# STST_PROGRESS (option progress): on, off or auto (default; on if stdout
# is a terminal, e.g. the console at shutdown).
coreProgressWanted() {
	case ${STST_PROGRESS:-$ststDef_progress} in
	on) return 0 ;;
	off) return 1 ;;
	*) [ -t 1 ] ;;
	esac
}

# coreCommit <view>
#
# Builds a new generation from the merged view, seals it and sets the
# pointers (see doc/design.rst, section "Commit"). Every step is reported;
# an error aborts without touching any valid state. The fault injection
# points carry the names of the steps.
coreCommit() {
	local view cur new rc
	view=$1
	cur=$(corePtrGet current) || cur=
	new=$(coreGenNext) || return 1

	if coreProgressWanted; then
		# The progress bar of the build gets lines of its own; the result
		# follows as the usual step line.
		einfo "Building generation $new:"
		storeCall genBuild "$view" "$new"
		rc=$?
		ebegin "Building generation $new"
		eend $rc || return 1
	else
		ebegin "Building generation $new"
		storeCall genBuild "$view" "$new"
		eend $? || return 1
	fi
	faultPoint commitBuilt

	ebegin "Sealing generation $new"
	storeCall genSeal "$new"
	eend $? || return 1
	faultPoint commitSealed

	ebegin "Setting pointers (current: ${cur:-none} -> $new)"
	rc=0
	if [ -n "$cur" ]; then
		ptrCall set "$stackStore" previous "$cur" || rc=1
	fi
	faultPoint commitPrevious
	[ $rc -eq 0 ] && { ptrCall set "$stackStore" current "$new" || rc=1; }
	faultPoint commitCurrent
	eend $rc || return 1

	if [ "${STST_VALIDATE:-$ststDef_validate}" = build ]; then
		coreValidate "$new" || return 1
	else
		faultPoint commitValid
		if [ "${STST_GC:-$ststDef_gc}" = auto ]; then
			coreGc || return 1
		fi
	fi
	return 0
}

# coreValidate [<gen>]
#
# Sets valid to <gen> (default: current) and cleans up according to
# STST_GC.
#
# With validate=build (the default), validation consists of the return
# codes of genBuild and genSeal (build, sync, superblock check, rename)
# only; coreCommit calls this function once those have succeeded.
#
# Extension point: a validation plugin would be called here, before the
# valid pointer is set, e.g. "validateCall check <gen>". Open questions
# (doc/design.rst, section "Validierung"): what to check beyond the
# superblock, running in the background, manual confirmation only.
coreValidate() {
	local gen
	gen=${1:-}
	if [ -z "$gen" ]; then
		gen=$(corePtrGet current) || {
			eerror "No valid current generation to validate"
			return 1
		}
	fi
	ebegin "Validating generation $gen"
	ptrCall set "$stackStore" valid "$gen"
	eend $? || return 1
	faultPoint commitValid
	if [ "${STST_GC:-$ststDef_gc}" = auto ]; then
		coreGc || return 1
	fi
	return 0
}

# coreGc
#
# Keeps current, valid and the keep-1 next older generations below
# current. Removes everything else: older generations, orphaned newer ones
# (aborted commits) and unsealed leftovers. If current cannot be
# resolved, only unsealed leftovers are removed.
coreGc() {
	local keep cur valid g n curNum older rc
	keep=${STST_KEEP:-$ststDef_keep}
	case $keep in
	'' | *[!0-9]* | 0)
		eerror "Invalid keep value: '$keep'"
		return 1
		;;
	esac
	rc=0
	ebegin "Cleaning up store"
	for g in $(storeCall genParts); do
		storeCall genRemovePart "$g" || rc=1
	done
	ptrCall clean "$stackStore" || rc=1
	if ! cur=$(corePtrGet current); then
		eend $rc "current is not resolvable, keeping all sealed generations"
		return $rc
	fi
	valid=$(corePtrGet valid) || valid=
	curNum=$(coreGenNum "$cur")
	# Walk older generations in descending order; the first keep-1 stay.
	older=0
	for g in $(storeCall genList | sort -r); do
		[ "$g" = "$cur" ] && continue
		[ "$g" = "$valid" ] && continue
		n=$(coreGenNum "$g")
		if [ "$n" -lt "$curNum" ]; then
			older=$((older + 1))
			[ $older -lt "$keep" ] && continue
		fi
		storeCall genRemove "$g" || rc=1
	done
	# Remove pointers to removed generations.
	if ptrCall get "$stackStore" previous >/dev/null &&
		! corePtrGet previous >/dev/null; then
		ptrCall del "$stackStore" previous || rc=1
	fi
	eend $rc
}

# --- Mount table --------------------------------------------------------
#
# Evaluation of /proc/self/mountinfo. Mount points containing whitespace
# (encoded there as \040) are not supported.

# coreMountsAt <path>
#
# Prints one line "<type> <source>" for every mount at <path>, in the
# order of the mount table (bottom first).
coreMountsAt() {
	local id parent dev root mp opts rest tail src
	while read -r id parent dev root mp opts rest; do
		[ "$mp" = "$1" ] || continue
		case $rest in
		'- '*) tail=${rest#- } ;;
		*) tail=${rest#* - } ;;
		esac
		src=${tail#* }
		printf '%s %s\n' "${tail%% *}" "${src%% *}"
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
}

# coreTopMount <path>: topmost mount at <path> as "<type> <source>".
coreTopMount() {
	coreMountsAt "$1" | tail -n 1
}

# coreIsMountType <path> <type>: is the topmost mount at <path> of <type>?
coreIsMountType() {
	local top
	top=$(coreTopMount "$1")
	[ "${top%% *}" = "$2" ]
}

# --- mksquashfs -----------------------------------------------------------

# coreMksquashfs <source> <image> [<mksquashfs argument>...]
#
# Runs mksquashfs. If it fails, it gets a second try with little memory: one
# compressor thread, one reader, small caches. This is slower, but may save
# changes that would be lost otherwise. It helps if
#
# * the OOM killer ended the first try (exit code 137), or
# * a quarter of the RAM, the default for the caches, is less than
#   mksquashfs 4.7 demands for its eight readers. With -b 1M these are
#   128 MB: it always fails with 512 MB of RAM.
#
# Other causes (no space) only fail twice. Interrupted by another signal, e.g.
# with Ctrl-C, there is no second try.
#
# Arguments of the caller come last and win, also -processors and -mem.
coreMksquashfs() {
	local src dst rc reader
	src=$1
	dst=$2
	shift 2
	mksquashfs "$src" "$dst" "$@"
	rc=$?
	case $rc in
	0) return 0 ;;
	137) ewarn "mksquashfs was killed, probably out of memory; second try with less memory" ;;
	*)
		[ $rc -lt 128 ] || return $rc
		ewarn "mksquashfs failed (exit code $rc); second try with less memory"
		;;
	esac
	rm -f "$dst"
	# Since 4.7; older versions have few readers anyway.
	reader=
	mksquashfs -help-all 2>&1 | grep -q -e '-single-reader' && reader=-single-reader
	# shellcheck disable=SC2086 # empty or one word
	mksquashfs "$src" "$dst" -processors 1 $reader -mem 16M "$@"
}
