# shellcheck shell=sh
#
# stst - configuration from fstab and /etc/conf.d
#
# A stack is described by:
#
#   /etc/conf.d/stst            general defaults (STST_<KEY>) and
#                               stack-specific values (STST_<KEY>_<name>)
#   /etc/conf.d/stst.<name>     stack-specific values (STST_<KEY>)
#   fstab, type "stst"          stack-specific values (options)
#
# Rules (doc/design.rst, section "conf.d"):
#
#   * General defaults apply as long as no specific source sets the key.
#   * Specific sources are: STST_<KEY>_<name> in conf.d/stst,
#     conf.d/stst.<name> and the fstab line. A key set more than once by
#     specific sources is an error, even with equal values.
#
# In variable names, <name> is written with "_" in place of every
# character other than letters and digits: kernel-src ->
# STST_UPPER_kernel_src. Stack names start with a lowercase letter, so
# the name part can never be mistaken for a key such as UPPER_SIZE.
#
# Result of configLoad: STST_NAME and all STST_<KEY>; keys that are not
# set are empty. stackSetup takes over from there.
#
# SPDX-License-Identifier: GPL-2.0-only

# Keys a configuration may set.
configKeys='SOURCE TARGET STORE UPPER UPPER_SIZE UPPER_PATH LOWER MODE COMMIT'
configKeys="$configKeys KEEP GC VALIDATE PTR ONERROR RUN SQUASHFS_COMP"
configKeys="$configKeys SQUASHFS_OPTS OVL_OPTS"

# fstab options that belong to mount(8) and are ignored by stst.
configMountOpts='defaults auto noauto nofail _netdev user nouser users'

# Options from the design that this stage does not implement yet.
configLaterOpts='stages checkpoint fold.max clone'

# configIsStackName <name>
configIsStackName() {
	case $1 in
	'' | [!a-z]* | *[!a-z0-9._-]*) return 1 ;;
	esac
	return 0
}

# configVarSuffix <name>: name part for variable names.
configVarSuffix() {
	printf '%s\n' "$1" | tr -c 'a-zA-Z0-9\n' '_'
}

# configSplitOpts <options>: comma-separated options, one per line.
configSplitOpts() {
	printf '%s\n' "$1" | tr ',' '\n'
}

# configOptName <options>: value of name= or empty.
configOptName() {
	local o
	while IFS= read -r o; do
		case $o in name=*) printf '%s\n' "${o#name=}" ;; esac
	done <<EOT
$(configSplitOpts "$1")
EOT
}

# configNameFromTarget <mountpoint>: / -> root, /usr/src -> usr-src
configNameFromTarget() {
	local n
	n=${1#/}
	n=${n%/}
	[ -n "$n" ] || n=root
	printf '%s\n' "$n" | tr '/' '-'
}

# configKeyFromOpt <option>: upper.size -> UPPER_SIZE
configKeyFromOpt() {
	printf '%s\n' "$1" | tr 'a-z.' 'A-Z_'
}

# configReadFile <file> [<suffix>]
#
# Sources a conf.d fragment in a subshell and prints one line
# "<KEY>=<value>" for every key it sets. With <suffix>, it also prints the
# stack-specific values STST_<KEY>_<suffix> as "@<KEY>=<value>".
configReadFile() {
	(
		for configK in $configKeys; do
			unset "STST_$configK"
			[ -n "${2:-}" ] && unset "STST_${configK}_$2"
		done
		# shellcheck disable=SC1090
		. "$1" || exit 1
		for configK in $configKeys; do
			eval "configSet=\${STST_$configK+x} configVal=\${STST_$configK-}"
			# shellcheck disable=SC2154 # set by eval
			[ -n "$configSet" ] && printf '%s=%s\n' "$configK" "$configVal"
			if [ -n "${2:-}" ]; then
				eval "configSet=\${STST_${configK}_$2+x} configVal=\${STST_${configK}_$2-}"
				[ -n "$configSet" ] && printf '@%s=%s\n' "$configK" "$configVal"
			fi
		done
		exit 0
	)
}

# configFstabLine <name>
#
# Finds the stst line of the stack in fstab (by name= or derived from the
# mount point) and prints it as "<source> <target> <options>". Exit code 1
# if there is none, 2 if there are several.
configFstabLine() {
	local spec file type opts rest name found
	found=
	[ -r "${STST_FSTAB:-/etc/fstab}" ] || return 1
	while read -r spec file type opts rest; do
		case $spec in '' | '#'*) continue ;; esac
		[ "$type" = stst ] || continue
		name=$(configOptName "$opts")
		[ -n "$name" ] || name=$(configNameFromTarget "$file")
		[ "$name" = "$1" ] || continue
		if [ -n "$found" ]; then
			eerror "Stack $1 is defined twice in ${STST_FSTAB:-/etc/fstab}"
			return 2
		fi
		found="$spec $file $opts"
	done <"${STST_FSTAB:-/etc/fstab}"
	[ -n "$found" ] || return 1
	printf '%s\n' "$found"
}

# configFstabValues <source> <target> <options>
#
# Prints the fstab values as "<KEY>=<value>". Unknown options are an
# error; ovl.* options are combined into OVL_OPTS.
configFstabValues() {
	local o k v ovl
	case "$1$2" in
	*\\*)
		eerror "Escaped characters in fstab fields are not supported: $1 $2"
		return 1
		;;
	esac
	printf 'SOURCE=%s\nTARGET=%s\n' "$1" "$2"
	ovl=
	while IFS= read -r o; do
		case $o in
		'') continue ;;
		name=*) continue ;;
		x-*) continue ;;
		ovl.*=*)
			o=${o#ovl.}
			ovl=${ovl:+$ovl,}$o
			continue
			;;
		*=*)
			k=${o%%=*}
			v=${o#*=}
			;;
		*)
			k=$o
			v=
			;;
		esac
		case " $configMountOpts " in
		*" $k "*) continue ;;
		esac
		case " $configLaterOpts " in
		*" $k "*)
			eerror "fstab option '$k' is not supported yet"
			return 1
			;;
		esac
		k=$(configKeyFromOpt "$k")
		case " $configKeys " in
		*" $k "*) ;;
		*)
			eerror "Unknown fstab option '$o'"
			return 1
			;;
		esac
		case $k in
		SOURCE | TARGET | SQUASHFS_OPTS | OVL_OPTS | RUN)
			eerror "Option '$o' is not allowed in fstab"
			return 1
			;;
		esac
		printf '%s=%s\n' "$k" "$v"
	done <<EOT
$(configSplitOpts "$3")
EOT
	[ -n "$ovl" ] && printf 'OVL_OPTS=%s\n' "$ovl"
	return 0
}

# configLoad <name>
#
# Sets STST_NAME and STST_<KEY> for the stack <name> and reports keys set
# by more than one specific source as errors.
configLoad() {
	local name suffix dir general special fstab line k v src rc configSrc
	name=$1
	configIsStackName "$name" || {
		eerror "Invalid stack name '$name' (lowercase letter first; a-z, 0-9, '.', '_', '-')"
		return 1
	}
	suffix=$(configVarSuffix "$name")
	dir=${STST_CONFDIR:-/etc/conf.d}

	general=
	if [ -r "$dir/stst" ]; then
		general=$(configReadFile "$dir/stst" "$suffix") || {
			eerror "Reading $dir/stst failed"
			return 1
		}
	fi
	special=
	if [ -r "$dir/stst.$name" ]; then
		special=$(configReadFile "$dir/stst.$name" "$suffix") || {
			eerror "Reading $dir/stst.$name failed"
			return 1
		}
	fi
	fstab=
	line=$(configFstabLine "$name")
	case $? in
	0)
		# Split the fields on purpose.
		# shellcheck disable=SC2086
		fstab=$(configFstabValues $line) || return 1
		;;
	1) ;;
	*) return 1 ;;
	esac
	# A stack exists only if a specific source names it.
	case "
$general" in
	*"
@"*) ;;
	*)
		if [ -z "$special$fstab" ]; then
			eerror "Stack $name is neither in ${STST_FSTAB:-/etc/fstab} nor in $dir/stst.$name"
			return 1
		fi
		;;
	esac

	rc=0
	# shellcheck disable=SC2034 # evaluated by stackSetup
	STST_NAME=$name
	for k in $configKeys; do
		src=
		v=
		# General default.
		if configPick "$general" "$k"; then
			v=$configPicked
		fi
		# Specific sources: at most one.
		if configPick "$general" "@$k"; then
			src="$dir/stst (STST_${k}_$suffix)"
			v=$configPicked
		fi
		for configSrc in "special:$dir/stst.$name" "fstab:${STST_FSTAB:-/etc/fstab}"; do
			case $configSrc in
			special:*)
				if configPick "$special" "$k" && configPick "$special" "@$k"; then
					eerror "Stack $name: $k is set twice in ${configSrc#*:} (STST_$k and STST_${k}_$suffix)"
					rc=1
				fi
				configPick "$special" "$k" || configPick "$special" "@$k" || continue
				;;
			fstab:*) configPick "$fstab" "$k" || continue ;;
			esac
			if [ -n "$src" ]; then
				eerror "Stack $name: $k is set in $src and in ${configSrc#*:}"
				rc=1
			fi
			src=${configSrc#*:}
			v=$configPicked
		done
		eval "STST_$k=\$v"
	done
	return $rc
}

# configPick <values> <key>: value of the key into configPicked.
# Succeeds if the key occurs in <values> (the last one wins).
configPick() {
	local line found
	found=1
	configPicked=
	while IFS= read -r line; do
		case $line in
		"$2="*)
			configPicked=${line#"$2="}
			found=0
			;;
		esac
	done <<EOT
$1
EOT
	return $found
}

# configList: names of all stacks from fstab and conf.d, one per line.
configList() {
	local spec file type opts rest name f
	{
		if [ -r "${STST_FSTAB:-/etc/fstab}" ]; then
			while read -r spec file type opts rest; do
				case $spec in '' | '#'*) continue ;; esac
				[ "$type" = stst ] || continue
				name=$(configOptName "$opts")
				[ -n "$name" ] || name=$(configNameFromTarget "$file")
				printf '%s\n' "$name"
			done <"${STST_FSTAB:-/etc/fstab}"
		fi
		for f in "${STST_CONFDIR:-/etc/conf.d}"/stst.*; do
			[ -r "$f" ] || continue
			printf '%s\n' "${f##*/stst.}"
		done
	} | sort -u
}
