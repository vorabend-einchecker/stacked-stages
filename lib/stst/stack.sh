# shellcheck shell=sh
# The plugin variables are evaluated by the core.
# shellcheck disable=SC2034
#
# stst - mount, unmount and commit a stack
#
# Every step is reported with ebegin/eend, like in an OpenRC script.
# Mounting is repeatable: steps that are already done are detected and
# reported as successful.
#
# Requires core.sh. stackSetup takes the configuration from the STST_*
# variables, which config.sh fills from fstab and conf.d.
#
# SPDX-License-Identifier: GPL-2.0-only

# stackSetup
#
# Copies STST_* into the internal variables and checks them.
stackSetup() {
	stackName=${STST_NAME:-}
	stackStore=${STST_SOURCE:-}
	stackTarget=${STST_TARGET:-}
	stackLower=${STST_LOWER:-$stackTarget}
	stackRun=${STST_RUN:-$ststDefRun}/$stackName
	stackUpperPath=${STST_UPPER_PATH:-$stackRun/rw}
	storePlugin=${STST_STORE:-}
	upperPlugin=${STST_UPPER:-$ststDef_upper}
	ptrPlugin=${STST_PTR:-$ststDef_ptr}

	local v
	for v in "$stackName" "$stackStore" "$stackTarget" "$storePlugin"; do
		if [ -z "$v" ]; then
			eerror "Incomplete stack: name, source, target and store are required"
			return 1
		fi
	done
	for v in "$stackStore" "$stackTarget" "$stackLower" "$stackUpperPath"; do
		case $v in
		/*) ;;
		*)
			eerror "Not an absolute path: '$v'"
			return 1
			;;
		esac
		case $v in
		*' '* | *'	'*)
			eerror "Paths with whitespace are not supported: '$v'"
			return 1
			;;
		esac
	done
	# Store and upper must not be inside the stack: a commit would read
	# itself, and the store would be hidden below the overlay. The root
	# stack is the exception: stst-init moves store and upper below
	# /.stst-mnt before the switch (doc/design.rst, Root-Stapel).
	if [ "$storePlugin" = plain ] && [ "$stackTarget" != / ]; then
		eerror "store=plain is for the root stack only"
		return 1
	fi
	if [ "$stackTarget" != / ]; then
		for v in "$stackStore" "$stackUpperPath"; do
			case $v/ in
			"$stackTarget"/*)
				eerror "$v must not be inside the stack at $stackTarget"
				return 1
				;;
			esac
		done
	fi
	# Format of the deltas of the root stack (checkpoint); squashfs only so
	# far, a directory format may follow.
	case ${STST_FSCK:-$ststDef_fsck} in
	auto | force | off) ;;
	*)
		eerror "Invalid fsck value: '$STST_FSCK' (auto, force, off)"
		return 1
		;;
	esac
	case ${STST_FOLD_CHECKSUM:-$ststDef_fold_checksum} in
	auto | on | off) ;;
	*)
		eerror "Invalid fold.checksum value: '$STST_FOLD_CHECKSUM' (auto, on, off)"
		return 1
		;;
	esac
	case ${STST_DELTA_FORMAT:-$ststDef_delta_format} in
	squashfs) ;;
	*)
		eerror "Invalid delta.format value: '$STST_DELTA_FORMAT' (only squashfs)"
		return 1
		;;
	esac
	case ${STST_ONERROR:-$ststDef_onerror} in
	ro | fail) ;;
	*)
		eerror "Invalid onerror value: '$STST_ONERROR'"
		return 1
		;;
	esac
	return 0
}

# --- Runtime record -----------------------------------------------------
#
# <run>/<name>/stack holds the definition the stack was mounted with
# (doc/design.rst, "Laufzeitdatensatz"). Later operations on the mounted
# stack use it, because the configuration may already describe the next
# boot.

# stackRecordFile [<name>]: path of the record.
stackRecordFile() {
	printf '%s/%s/stack\n' "${STST_RUN:-$ststDefRun}" "${1:-$stackName}"
}

# stackRecordWrite: write the record of the current stack.
stackRecordWrite() {
	mkdir -p "$stackRun" || return 1
	printf 'managed-by=%s\ndefined-by=%s\nsource=%s\nstore=%s\ntarget=%s\noptions=%s\nfstab=%s\n' \
		"${STST_MANAGED_BY:-mount}" "${STST_DEFINED_BY:-mount options}" \
		"${STST_SOURCE_SPEC:-$stackStore}" "$stackStore" "$stackTarget" \
		"${STST_OPTIONS:-}" "${STST_FSTAB_OPTS:-}" >"$stackRun/stack.tmp" &&
		mv -f "$stackRun/stack.tmp" "$stackRun/stack"
}

# stackRecordRead <file>
#
# Loads a record. The definition is parsed again, but the store path is
# the one recorded at mount time, not resolved anew: STST_STOREDIR may
# have changed since.
stackRecordRead() {
	local line managed defined src store tgt opts fstab
	[ -r "$1" ] || return 1
	while IFS= read -r line; do
		case $line in
		managed-by=*) managed=${line#managed-by=} ;;
		defined-by=*) defined=${line#defined-by=} ;;
		source=*) src=${line#source=} ;;
		store=*) store=${line#store=} ;;
		target=*) tgt=${line#target=} ;;
		options=*) opts=${line#options=} ;;
		fstab=*) fstab=${line#fstab=} ;;
		esac
	done <"$1"
	configParse "${src:-}" "${tgt:-}" "${opts:-}" || return 1
	STST_SOURCE=${store:-$STST_SOURCE}
	STST_MANAGED_BY=${managed:-mount}
	STST_DEFINED_BY=${defined:-mount options}
	STST_FSTAB_OPTS=${fstab:-}
}

# stackRecordFindTarget <mount point>: name of the stack whose record has
# this target.
stackRecordFindTarget() {
	local f line
	for f in "${STST_RUN:-$ststDefRun}"/*/stack; do
		[ -r "$f" ] || continue
		while IFS= read -r line; do
			if [ "$line" = "target=$1" ]; then
				f=${f%/stack}
				printf '%s\n' "${f##*/}"
				return 0
			fi
		done <"$f"
	done
	return 1
}

# stackFindMounted <name>: print the mount point of the overlay of a
# mounted stack, found by its source stst:<name>@<gen> in mountinfo.
stackFindMounted() {
	local id parent dev root mp opts rest tail src
	while read -r id parent dev root mp opts rest; do
		case $rest in
		'- '*) tail=${rest#- } ;;
		*) tail=${rest#* - } ;;
		esac
		[ "${tail%% *}" = overlay ] || continue
		src=${tail#* }
		src=${src%% *}
		case $src in
		"stst:$1@"*)
			printf '%s\n' "$mp"
			return 0
			;;
		esac
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
	return 1
}

# stackMountedNames: names of all stacks mounted with an overlay.
stackMountedNames() {
	local id parent dev root mp opts rest tail src
	while read -r id parent dev root mp opts rest; do
		case $rest in
		'- '*) tail=${rest#- } ;;
		*) tail=${rest#* - } ;;
		esac
		[ "${tail%% *}" = overlay ] || continue
		src=${tail#* }
		src=${src%% *}
		case $src in
		stst:*@*)
			src=${src#stst:}
			printf '%s\n' "${src%@*}"
			;;
		esac
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
}

# stackEnsureRun
#
# Without an initramfs, nothing is mounted at /run before OpenRC starts.
# If the run directory lies below /run and /run is not a mount point,
# mount a tmpfs there (mode=0755, nosuid, nodev, STST_RUNSIZE, default
# 128m). The whole system uses it afterwards.
stackEnsureRun() {
	case ${STST_RUN:-$ststDefRun}/ in
	/run/*) ;;
	*) return 0 ;;
	esac
	[ -n "$(coreMountsAt /run)" ] && return 0
	ebegin "Mounting tmpfs at /run"
	mkdir -p /run &&
		mount -t tmpfs -o "mode=0755,nosuid,nodev,size=${STST_RUNSIZE:-$ststDefRunsize}" run /run
	eend $?
}

# stackSource <gen>: source of the overlay, self-describing in mountinfo.
stackSource() {
	printf 'stst:%s@%s\n' "$stackName" "$1"
}

# stackOverlayGen: print the generation of the overlay mounted at the
# target.
stackOverlayGen() {
	local top src
	top=$(coreTopMount "$stackTarget")
	[ "${top%% *}" = overlay ] || return 1
	src=${top#* }
	case $src in
	"stst:$stackName@"*) printf '%s\n' "${src#"stst:$stackName@"}" ;;
	*) return 1 ;;
	esac
}

# stackGenMounted <gen>
#
# 0: the generation is mounted at stackLower; 1: no squashfs there;
# 2: a different squashfs is mounted there.
stackGenMounted() {
	local line dev backing want found
	found=1
	want=$(readlink -f "$(storeCall genFile "$1")")
	while read -r line; do
		[ "${line%% *}" = squashfs ] || continue
		found=2
		dev=${line#* }
		dev=${dev##*/}
		backing=/sys/block/$dev/loop/backing_file
		if [ -r "$backing" ]; then
			[ "$(readlink -f "$(cat "$backing")")" = "$want" ] && return 0
		else
			# Cannot be checked without sysfs; treat it as ours.
			return 0
		fi
	done <<EOT
$(coreMountsAt "$stackLower")
EOT
	return $found
}

# stackDiag: report pointers and generations for diagnosis.
stackDiag() {
	local p g
	for p in current valid previous; do
		g=$(ptrCall get "$stackStore" "$p") || g=missing
		einfo "Pointer $p: $g"
	done
	einfo "Sealed generations: $(storeCall genList | tr '\n' ' ')"
	einfo "Unsealed leftovers: $(storeCall genParts | tr '\n' ' ')"
}

# stackDegraded <message>
#
# Upper or overlay failed, the generation is visible read-only. Depending
# on STST_ONERROR this is a warning (exit code 0) or an error.
stackDegraded() {
	ewarn "$1"
	ewarn "$stackName: only the read-only generation is available at $stackTarget"
	[ "${STST_ONERROR:-$ststDef_onerror}" = ro ]
}

# stackMount
stackMount() {
	local rc
	einfo "Mounting $stackName staged stack at $stackTarget"
	eindent
	stackEnsureRun || {
		eoutdent
		return 1
	}
	stackMountSteps
	rc=$?
	# The record is written whenever the generation is mounted, also in
	# degraded mode, so that later operations find the definition.
	if stackGenMounted "$(corePtrGet current 2>/dev/null)" 2>/dev/null; then
		ebegin "Runtime record $stackRun/stack"
		stackRecordWrite
		eend $? || rc=1
	fi
	eoutdent
	return $rc
}

stackMountSteps() {
	local gen ovGen dirs upper work

	ebegin "Store $stackStore"
	[ -d "$stackStore" ]
	eend $? "Store not found, $stackTarget is unchanged" || return 1

	if ! gen=$(corePtrGet current); then
		eerror "No valid current generation in $stackStore"
		stackDiag
		return 1
	fi

	ebegin "Generation $gen (read-only) at $stackLower"
	stackGenMounted "$gen"
	case $? in
	0) eend 0 ;;
	1)
		mkdir -p "$stackLower" && storeCall genMount "$gen" "$stackLower"
		eend $? "Mounting generation $gen failed" || {
			stackDiag
			return 1
		}
		;;
	*)
		eend 1 "Another squashfs is mounted at $stackLower"
		return 1
		;;
	esac

	if [ "$upperPlugin" = none ]; then
		einfo "No upper stage, stack is read-only by configuration"
		return 0
	fi

	ebegin "Upper $(upperCall describe)"
	upperCall mount "$gen"
	eend $? || {
		stackDegraded "Upper stage failed"
		return
	}

	ebegin "Overlay $(stackSource "$gen") at $stackTarget"
	if ovGen=$(stackOverlayGen); then
		[ "$ovGen" = "$gen" ]
		eend $? "Overlay of generation $ovGen is already mounted" || return 1
		return 0
	fi
	if coreIsMountType "$stackTarget" overlay; then
		eend 1 "A foreign overlay is mounted at $stackTarget"
		return 1
	fi
	dirs=$(upperCall dirs)
	upper=${dirs%%"
"*}
	work=${dirs#*"
"}
	mount -t overlay -o "lowerdir=$stackLower,upperdir=$upper,workdir=$work,$(coreListCommas "$(coreOptValue ovl.opts)")" \
		"$(stackSource "$gen")" "$stackTarget"
	eend $? || {
		stackDegraded "Overlay failed"
		return
	}
	return 0
}

# stackBusy: is the stack in use? Without fuser it counts as in use.
stackBusy() {
	if ! command -v fuser >/dev/null 2>&1; then
		eerror "fuser not found, cannot check whether $stackTarget is in use"
		return 0
	fi
	fuser -m "$stackTarget" >/dev/null 2>&1
}

# --- Signal files -------------------------------------------------------
#
# Signal files in the root of the stack (doc/design.rst, "Signaldateien"):
#
#   .stst-commit-once      commit at the next unmount; removed before the
#                          build
#   .stst-commit-always    commit at every unmount; part of the generation
#   .stst-nocommit-once    no commit at the next unmount; removed then
#   .stst-nocommit-always  no commit at any unmount; part of the generation
#
# A commit request wins over a no-commit request: losing data is worse
# than an unwanted generation. Only files owned by signal.owner count
# (default root; "any" accepts every owner).

# stackSignalValid <file>: does the signal file exist and is it owned by
# signal.owner?
stackSignalValid() {
	local want uid
	[ -f "$1" ] || return 1
	want=${STST_SIGNAL_OWNER:-$ststDef_signal_owner}
	[ "$want" = any ] && return 0
	uid=$(stat -c %u "$1" 2>/dev/null) || return 1
	if [ "$uid" != "$(id -u "$want" 2>/dev/null)" ]; then
		ewarn "Ignoring $1: not owned by $want"
		return 1
	fi
	return 0
}

# stackSignalsRemoveOnce: remove the -once signal files, so that they are
# neither committed nor reused.
stackSignalsRemoveOnce() {
	rm -f "${stackTarget%/}/.stst-commit-once" "${stackTarget%/}/.stst-nocommit-once"
}

# stackWantsCommit: commit when unmounting?
stackWantsCommit() {
	local f
	for f in .stst-commit-once .stst-commit-always; do
		if stackSignalValid "${stackTarget%/}/$f"; then
			einfo "Commit requested by ${stackTarget%/}/$f"
			return 0
		fi
	done
	for f in .stst-nocommit-once .stst-nocommit-always; do
		if stackSignalValid "${stackTarget%/}/$f"; then
			einfo "Commit suppressed by ${stackTarget%/}/$f"
			return 1
		fi
	done
	[ "${STST_COMMIT:-$ststDef_commit}" = shutdown ]
}

# stackHooks <hook>: run the executable files in <hookdir>/<hook>/, sorted
# by name. Names with other characters than letters, digits, "-" and "_" are
# skipped, like run-parts does (backups, files of package managers). A hook
# that fails ends the series with exit code 1.
stackHooks() {
	local dir file
	dir=${STST_HOOKDIR:-$ststDef_hookdir}/$1
	for file in "$dir"/*; do
		case ${file##*/} in
		*[!A-Za-z0-9_-]*) continue ;;
		esac
		if [ ! -f "$file" ] || [ ! -x "$file" ]; then
			continue
		fi
		einfo "Hook $1/${file##*/}"
		(
			STST_HOOK=$1
			export STST_HOOK STST_NAME STST_SOURCE STST_TARGET STST_OPTIONS
			exec "$file"
		) </dev/null || {
			eerror "Hook $1/${file##*/} failed"
			return 1
		}
	done
	return 0
}

# stackCommitView [force]
#
# Commits the merged view of the mounted stack. Refuses if the stack is in
# use, if no overlay is mounted, and if the mounted generation is not
# current (e.g. after a pointer was changed by hand). The -once signal
# files are removed first; without other changes there is nothing to
# commit, also not for a commit signal.
stackCommitView() {
	local gen cur
	if ! gen=$(stackOverlayGen); then
		eerror "$stackName is not mounted with an overlay, nothing to commit"
		return 1
	fi
	cur=$(corePtrGet current) || cur=
	if [ "$gen" != "$cur" ]; then
		eerror "Mounted generation $gen is not current (${cur:-none}), refusing to commit"
		return 1
	fi
	ebegin "Checking $stackTarget for users"
	! stackBusy
	eend $? "$stackTarget is in use, refusing to commit" || return 1
	stackSignalsRemoveOnce
	# Before the check for changes: a hook may create or remove files.
	if ! stackHooks preCommit; then
		eerror "Nothing committed"
		return 1
	fi
	if [ "${1:-}" != force ] && upperCall isEmpty; then
		einfo "No changes in the upper stage, skipping commit"
		return 0
	fi
	coreCommit "$stackTarget"
}

# stackUmount [nocommit]
stackUmount() {
	local rc
	einfo "Unmounting $stackName staged stack at $stackTarget"
	eindent
	stackUmountSteps "$@"
	rc=$?
	eoutdent
	return $rc
}

stackUmountSteps() {
	local gen
	if stackOverlayGen >/dev/null; then
		if [ "${1:-}" != nocommit ]; then
			if stackWantsCommit; then
				stackCommitView || return 1
			fi
		fi
		stackSignalsRemoveOnce
		ebegin "Unmounting overlay at $stackTarget"
		umount "$stackTarget"
		eend $? "$stackTarget is in use" || return 1
	elif [ "$upperPlugin" != none ] && [ "${1:-}" != nocommit ] && ! upperCall isEmpty; then
		# The merged view is gone, a commit is impossible. Never discard
		# changes silently.
		eerror "The overlay at $stackTarget is not mounted, but the upper stage holds changes"
		eerror "Mount the stack again to commit them, or discard them explicitly (stst discard $stackName)"
		return 1
	fi

	ebegin "Discarding upper $(upperCall describe)"
	upperCall discard
	eend $? || return 1

	if coreIsMountType "$stackLower" squashfs; then
		gen=$(stackLowerGen) || {
			eerror "The squashfs at $stackLower does not belong to $stackStore, leaving it mounted"
			return 1
		}
		ebegin "Unmounting generation $gen at $stackLower"
		umount "$stackLower"
		eend $? || return 1
	fi
	rm -f "$stackRun/stack"
	rmdir "$stackRun" 2>/dev/null
	return 0
}

# stackLowerGen: generation of the squashfs mounted at stackLower, known
# from the backing file of its loop device. Exit code 1 if it does not
# belong to this store or cannot be determined.
stackLowerGen() {
	local top dev backing gen store
	top=$(coreTopMount "$stackLower")
	[ "${top%% *}" = squashfs ] || return 1
	dev=${top#* }
	backing=/sys/block/${dev##*/}/loop/backing_file
	[ -r "$backing" ] || return 1
	backing=$(readlink -f "$(cat "$backing")")
	store=$(readlink -f "$stackStore/gen")
	case $backing in
	"$store"/*) ;;
	*) return 1 ;;
	esac
	gen=${backing##*/}
	printf '%s\n' "${gen%.sqfs}"
}

# stackCommit [force]
#
# Commit while running: new generation from the merged view, then the
# stack is mounted again on the new generation.
stackCommit() {
	local rc
	einfo "Committing $stackName staged stack at $stackTarget"
	eindent
	stackCommitView "$@"
	rc=$?
	eoutdent
	[ $rc -eq 0 ] || return $rc
	# Nothing committed: the mounted generation is still current.
	[ "$(stackOverlayGen)" = "$(corePtrGet current)" ] && return 0
	stackUmount nocommit && stackMount
}

# --- Operations shared by the command stst and the OpenRC service -------

# stackMountsBelow <path>: are there mounts below <path>?
stackMountsBelow() {
	local id parent dev root mp rest
	while read -r id parent dev root mp rest; do
		case $mp in
		"$1"/*) return 0 ;;
		esac
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}"
	return 1
}

# stackClearTree <path>: remove the content of <path>, keep <path> itself.
stackClearTree() {
	local f
	for f in "$1"/* "$1"/.*; do
		case ${f##*/} in
		'.' | '..') continue ;;
		esac
		[ -e "$f" ] || [ -L "$f" ] || continue
		rm -rf "$f" || return 1
	done
	sync
}

# stackInit [clear]: first generation from the tree at the mount point.
stackInit() {
	local rc
	if corePtrGet current >/dev/null; then
		eerror "$stackName already has a current generation"
		return 1
	fi
	if stackOverlayGen >/dev/null || coreIsMountType "$stackLower" squashfs; then
		eerror "$stackName is mounted, unmount it first"
		return 1
	fi
	if [ ! -d "$stackTarget" ]; then
		eerror "$stackTarget does not exist"
		return 1
	fi
	# rm -rf must not reach into other file systems below the tree.
	if [ "${1:-}" = clear ] && stackMountsBelow "$stackTarget"; then
		eerror "There are mounts below $stackTarget, refusing to clear it"
		return 1
	fi
	einfo "Creating first generation of $stackName from $stackTarget"
	eindent
	mkdir -p "$stackStore" && coreCommit "$stackTarget"
	rc=$?
	if [ $rc -eq 0 ] && [ "${1:-}" = clear ]; then
		ebegin "Clearing $stackTarget"
		stackClearTree "$stackTarget"
		eend $?
		rc=$?
	fi
	eoutdent
	[ $rc -eq 0 ] || return $rc
	if [ "${1:-}" != clear ]; then
		einfo "The tree below $stackTarget is unchanged; the mounted stack hides it."
	fi
	return 0
}

stackPrint() {
	printf '%-12s %s\n' "$1" "$2"
}

# stackInfo: state of the stack.
stackInfo() {
	local gen p g
	stackPrint stack "$stackName"
	stackPrint managed-by "${STST_MANAGED_BY:-mount}"
	stackPrint defined-by "${STST_DEFINED_BY:-mount options}"
	if [ "${STST_SOURCE_SPEC:-$stackStore}" = "$stackStore" ]; then
		stackPrint source "$stackStore"
	else
		stackPrint source "$STST_SOURCE_SPEC ($stackStore)"
	fi
	stackPrint store "$storePlugin"
	stackPrint target "$stackTarget"
	stackPrint options "${STST_OPTIONS:-}"
	if gen=$(stackOverlayGen); then
		stackPrint mounted "generation $gen with upper $upperPlugin"
		if upperCall isEmpty; then
			stackPrint changes no
		else
			stackPrint changes yes
		fi
	elif coreIsMountType "$stackLower" squashfs; then
		stackPrint mounted "generation only (read-only)"
		stackPrint changes -
	else
		stackPrint mounted no
		stackPrint changes -
	fi
	# A store without generations (plain) has no pointers and no
	# generation files: the tree is changed in place.
	if [ "$(storeCall caps)" = inplace ]; then
		stackPrint generation "plain (in place)"
		# Checkpoint requested with stst commit (once or force).
		[ -r "$stackRun/commit" ] && stackPrint requested "$(cat "$stackRun/commit")"
		# Result of the check by stst-init.
		[ -r "$stackRun/fsck" ] && stackPrint fsck "$(cat "$stackRun/fsck")"
		# Deltas of the root stack waiting for the fold at the next boot.
		stackPrint deltas "$(for g in "$stackLower"/.stst-delta.[0-9]*; do
			[ -f "$g" ] && printf '%s ' "${g##*.}"
		done)"
		return 0
	fi
	for p in current valid previous; do
		if g=$(ptrCall get "$stackStore" "$p"); then
			corePtrGet "$p" >/dev/null || g="$g (dangling)"
		else
			g=-
		fi
		stackPrint "$p" "$g"
	done
	stackPrint generations "$(storeCall genList | tr '\n' ' ')"
	stackPrint leftovers "$(storeCall genParts | tr '\n' ' ')"
	return 0
}
