# shellcheck shell=sh
#
# stst - busy plugin "proc"
#
# Searches /proc for the users of mounts. The kernel counts users per mount, so
# the search goes by mount id: fdinfo tells it for every open file. A working
# directory, a root or a mapped file (also a running program) has no fdinfo;
# opening it through its link in /proc gives us one. Its path alone does not
# tell enough: the same path may lie on a mount hidden below the stack, or in
# another mount namespace.
#
# Not found: bound unix sockets, loop devices, threads with a table of open
# files of their own.
#
# SPDX-License-Identifier: GPL-2.0-only

# The links in /proc/<pid> have harmless names, and busybox find has no -lname.
# shellcheck disable=SC2012

busy_proc_caps() {
	echo proc
}

# busy_proc_users <path> [<path>]
busy_proc_users() {
	local ids id mp one two line link pid
	one=${1%/}
	two=${2:-$1}
	two=${two%/}
	[ -d /proc/self/fdinfo ] || return 1
	ids=
	while read -r id _ _ _ mp _; do
		case $mp in
		"$one" | "$one"/* | "$two" | "$two"/*) ids="$ids${ids:+|}$id" ;;
		esac
	done <"${STST_MOUNTINFO:-/proc/self/mountinfo}" || return 1
	[ -n "$ids" ] || return 0

	# Open files.
	grep -rlsE "^mnt_id:[[:space:]]*($ids)\$" /proc/[0-9]*/fdinfo 2>/dev/null |
		sed 's|^/proc/\([0-9]*\)/.*|\1 file|' | uniq

	# Working directories and roots: "... /proc/<pid>/cwd -> <path>"
	ls -ld /proc/[0-9]*/cwd /proc/[0-9]*/root 2>/dev/null |
		while read -r line; do
			busy_proc_below "$line" || continue
			link=${line%% -> *}
			link=/proc/${link#*/proc/}
			pid=${link#/proc/}
			busy_proc_onMount "$link" && echo "${pid%%/*} ${link##*/}"
		done

	# Mapped files. One per process is enough.
	grep -lsF -e " $one/" -e " $two/" /proc/[0-9]*/maps 2>/dev/null |
		while read -r link; do
			link=${link%/maps}
			ls -l "$link/map_files" 2>/dev/null | while read -r line; do
				busy_proc_below "$line" || continue
				line=${line%% -> *}
				if busy_proc_onMount "$link/map_files/${line##* }"; then
					echo "${link##*/} mapped"
					break
				fi
			done
		done
	return 0
}

# busy_proc_below <line of ls -l>: does the link point to one of the paths?
# This only saves the opening of all other links.
busy_proc_below() {
	case "$1/" in
	*" -> $one/"* | *" -> $one (deleted)/" | *" -> $two/"* | *" -> $two (deleted)/") return 0 ;;
	esac
	return 1
}

# busy_proc_onMount <link in /proc>: does the link lead to one of the mounts?
busy_proc_onMount() {
	local key val
	{
		while read -r key val; do
			[ "$key" = mnt_id: ] || continue
			case "|$ids|" in
			*"|$val|"*) return 0 ;;
			esac
			return 1
		done </proc/self/fdinfo/9
	} 9<"$1" 2>/dev/null
	return 1
}
