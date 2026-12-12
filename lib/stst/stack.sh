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
	stackRun=${STST_RUN:-/run/stst}/$stackName
	stackUpperPath=${STST_UPPER_PATH:-$stackRun/rw}
	storePlugin=${STST_STORE:-}
	upperPlugin=${STST_UPPER:-tmpfs}
	ptrPlugin=${STST_PTR:-symlink}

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
	# itself, and the store would be hidden below the overlay.
	for v in "$stackStore" "$stackUpperPath"; do
		case $v/ in
		"$stackTarget"/*)
			eerror "$v must not be inside the stack at $stackTarget"
			return 1
			;;
		esac
	done
	case ${STST_ONERROR:-ro} in
	ro | fail) ;;
	*)
		eerror "Invalid onerror value: '$STST_ONERROR'"
		return 1
		;;
	esac
	return 0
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
	[ "${STST_ONERROR:-ro}" = ro ]
}

# stackMount
stackMount() {
	local rc
	einfo "Mounting $stackName staged stack at $stackTarget"
	eindent
	stackMountSteps
	rc=$?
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
	mount -t overlay -o "lowerdir=$stackLower,upperdir=$upper,workdir=$work,redirect_dir=off,metacopy=off,index=off${STST_OVL_OPTS:+,$STST_OVL_OPTS}" \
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

# stackWantsCommit: commit when unmounting?
#
# commit-requested in the store takes precedence over everything else,
# because losing data is worse than an unwanted generation. After that,
# nocommit (volatile below /run, consumed here, or persistent in the
# store) suppresses the commit; otherwise commit= decides.
stackWantsCommit() {
	if [ -e "$stackStore/commit-requested" ]; then
		einfo "Commit requested by $stackStore/commit-requested"
		rm -f "$stackRun/nocommit"
		return 0
	fi
	if [ -e "$stackRun/nocommit" ]; then
		einfo "Commit suppressed by $stackRun/nocommit"
		rm -f "$stackRun/nocommit"
		return 1
	fi
	if [ -e "$stackStore/nocommit" ]; then
		einfo "Commit suppressed by $stackStore/nocommit"
		return 1
	fi
	[ "${STST_COMMIT:-manual}" = shutdown ]
}

# stackCommitView [force]
#
# Commits the merged view of the mounted stack. Refuses if the stack is in
# use, if no overlay is mounted, and if the mounted generation is not
# current (e.g. after a pointer was changed by hand).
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
	if [ "${1:-}" != force ] && upperCall isEmpty; then
		einfo "No changes in the upper stage, skipping commit"
		rm -f "$stackStore/commit-requested"
		return 0
	fi
	coreCommit "$stackTarget" || return 1
	rm -f "$stackStore/commit-requested"
	return 0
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
	if stackOverlayGen >/dev/null; then
		if [ "${1:-}" != nocommit ] && stackWantsCommit; then
			stackCommitView || return 1
		fi
		ebegin "Overlay at $stackTarget"
		umount "$stackTarget"
		eend $? "$stackTarget is in use" || return 1
	fi

	ebegin "Upper $(upperCall describe)"
	upperCall discard
	eend $? || return 1

	ebegin "Generation at $stackLower"
	if coreIsMountType "$stackLower" squashfs; then
		umount "$stackLower"
	fi
	eend $? || return 1
	rmdir "$stackRun" 2>/dev/null
	return 0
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
