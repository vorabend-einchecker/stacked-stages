# shellcheck shell=sh
# The STST_* variables are read by stackSetup and the hooks.
# shellcheck disable=SC2034
#
# stst - stack definition
#
# A stack is defined by a source, a target and an option string, exactly
# like any other file system. It is managed by one of two managers
# (doc/design.rst, "Zwei Verwaltungsarten"):
#
#   managed by mount    defined by an fstab line, the kernel command line
#                       or "mount -t stst -o ..."
#   managed by OpenRC   defined by rc.conf and /etc/conf.d as delivered by
#                       openrc-run, translated into the same option string
#
# configParse is the single parser for both. It sets STST_SOURCE (the
# resolved store path), STST_SOURCE_SPEC (the source as written),
# STST_TARGET, STST_NAME, STST_OPTIONS (normalised option string) and one
# STST_<KEY> per option; options that are not given are empty.
#
# The source is an absolute path or "%stst/<dir>", which stands for
# <dir> in the store directory STST_STOREDIR (default /var/lib/stst).
#
# List values (upper.opts, squashfs.opts, ovl.opts) separate their
# elements with "|"; each plugin converts the list for its tool.
#
# SPDX-License-Identifier: GPL-2.0-only

# Options of the option string, in canonical order.
configOpts='name store upper upper.opts upper.path lower mode commit commit.fs keep gc'
configOpts="$configOpts validate onerror busy hookdir ptr squashfs.comp"
configOpts="$configOpts squashfs.opts delta.format fold.checksum fsck ovl.opts signal.owner progress"

# Options that belong to mount(8) and are ignored by stst.
configMountOpts='defaults auto noauto nofail _netdev user nouser users owner'
configMountOpts="$configMountOpts noowner group nogroup rw comment"

# Options from the design that are not implemented yet.
configLaterOpts='stages checkpoint fold.max clone'

# Internal variables with the STST_ prefix that are not configuration.
configInternal='STST_LIBDIR STST_FUNCTIONS STST_FAULT STST_CONFDIR STST_RCCONF'
configInternal="$configInternal STST_FSTAB STST_MOUNTINFO STST_SWAPS STST_ETC STST_VERSION STST_SHELL"
configInternal="$configInternal STST_NAME STST_SOURCE STST_TARGET STST_OPTIONS"
configInternal="$configInternal STST_FSTAB_OPTS STST_MANAGED_BY STST_DEFINED_BY"
configInternal="$configInternal STST_HOOK STST_ACTION STST_GEN STST_GEN_FILE STST_GEN_OLD"
configInternal="$configInternal STST_RESULT STST_DISCARDED STST_VIEW STST_RUNSIZE STST_RUN"
configInternal="$configInternal STST_STOREDIR STST_SOURCE_SPEC"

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

# configVarOf <option>: upper.opts -> STST_UPPER_OPTS
configVarOf() {
	printf 'STST_%s\n' "$(printf '%s\n' "$1" | tr 'a-z.' 'A-Z_')"
}

# configNameFromTarget <mount point>: / -> root, /usr/src -> usr-src
configNameFromTarget() {
	local n
	n=${1#/}
	n=${n%/}
	[ -n "$n" ] || n=root
	printf '%s\n' "$n" | tr '/' '-'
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

# configReset: clear all configuration variables.
configReset() {
	local o
	for o in $configOpts; do
		unset "$(configVarOf "$o")"
	done
	unset STST_NAME STST_SOURCE STST_SOURCE_SPEC STST_TARGET STST_OPTIONS
	unset STST_FSTAB_OPTS STST_MANAGED_BY STST_DEFINED_BY
}

# configResolveSource <source>: print the store path of a source.
configResolveSource() {
	case $1 in
	%stst/?*) printf '%s/%s\n' "${STST_STOREDIR:-$ststDefStoredir}" "${1#%stst/}" ;;
	/*) printf '%s\n' "$1" ;;
	*) return 1 ;;
	esac
}

# configParse <source> <target> <options>
#
# Parses a stack definition. Mount options of mount(8) and x-* are
# ignored; unknown options, options of later stages and options given
# twice are errors.
configParse() {
	local o k v var seen norm set
	configReset
	case "$1$2" in
	*\\*)
		eerror "Escaped characters in source or target are not supported: $1 $2"
		return 1
		;;
	esac
	STST_SOURCE_SPEC=$1
	STST_SOURCE=$(configResolveSource "$1") || {
		eerror "Invalid source '$1': an absolute path or %stst/<dir> is required"
		return 1
	}
	STST_TARGET=$2
	seen=' '
	while IFS= read -r o; do
		case $o in
		'' | x-*) continue ;;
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
			eerror "Option '$k' is not supported yet"
			return 1
			;;
		esac
		case " $configOpts " in
		*" $k "*) ;;
		*)
			eerror "Unknown option '$o'"
			return 1
			;;
		esac
		case $seen in
		*" $k "*)
			eerror "Option '$k' is given twice"
			return 1
			;;
		esac
		seen="$seen$k "
		var=$(configVarOf "$k")
		eval "$var=\$v"
	done <<EOT
$(configSplitOpts "$3")
EOT
	STST_NAME=${STST_NAME:-$(configNameFromTarget "$2")}
	configIsStackName "$STST_NAME" || {
		eerror "Invalid stack name '$STST_NAME' (lowercase letter first; a-z, 0-9, '.', '_', '-')"
		return 1
	}
	# Normalised option string: name first, then all set options. An
	# option set to an empty value is kept: for squashfs.opts it replaces
	# the default.
	norm=name=$STST_NAME
	for k in $configOpts; do
		[ "$k" = name ] && continue
		eval "set=\${$(configVarOf "$k")+x} v=\${$(configVarOf "$k")-}"
		[ -n "$set" ] && norm=$norm,$k=$v
	done
	STST_OPTIONS=$norm
	return 0
}

# --- Managed by mount ---------------------------------------------------

# configFstabFind <name|mount point>
#
# Prints the stst line of the stack in fstab as "<source> <target>
# <options>". A stack is found by name= or the name derived from the
# mount point, or by its mount point. Exit code 1 if there is none,
# 2 if there are several.
configFstabFind() {
	local spec file type opts rest name found
	found=
	[ -r "${STST_FSTAB:-/etc/fstab}" ] || return 1
	while read -r spec file type opts rest; do
		case $spec in '' | '#'*) continue ;; esac
		[ "$type" = stst ] || continue
		name=$(configOptName "$opts")
		[ -n "$name" ] || name=$(configNameFromTarget "$file")
		[ "$name" = "$1" ] || [ "$file" = "$1" ] || continue
		if [ -n "$found" ]; then
			eerror "Stack $1 is defined twice in ${STST_FSTAB:-/etc/fstab}"
			return 2
		fi
		found="$spec $file $opts"
	done <"${STST_FSTAB:-/etc/fstab}"
	[ -n "$found" ] || return 1
	printf '%s\n' "$found"
}

# configFromFstab <name|mount point>: definition from the fstab line.
configFromFstab() {
	local line
	line=$(configFstabFind "$1") || return 1
	# Split the fields on purpose.
	# shellcheck disable=SC2086
	set -- $line
	configParse "$1" "$2" "$3" || return 1
	STST_FSTAB_OPTS=$3
	STST_MANAGED_BY=mount
	STST_DEFINED_BY=fstab
}

# --- Managed by OpenRC --------------------------------------------------

# configSourceOpenrc <name>
#
# Sources rc.conf, /etc/conf.d/stst and /etc/conf.d/stst.<name> in the
# order openrc-run does, starting from a clean definition like a fresh
# openrc-run process. Only needed outside openrc-run (command stst,
# tests); under openrc-run the environment already holds the result.
configSourceOpenrc() {
	local f
	configReset
	for f in "${STST_RCCONF:-/etc/rc.conf}" "${STST_CONFDIR:-/etc/conf.d}/stst" \
		"${STST_CONFDIR:-/etc/conf.d}/stst.$1"; do
		if [ -r "$f" ]; then
			# shellcheck disable=SC1090
			. "$f" || return 1
		fi
	done
	return 0
}

# configCheckEnv: warn about STST_* variables that are not known; they
# are most likely typing errors.
configCheckEnv() {
	local v o known
	for v in $(set | sed -n 's/^\(STST_[A-Za-z0-9_]*\)=.*/\1/p'); do
		case " $configInternal " in
		*" $v "*) continue ;;
		esac
		known=
		for o in $configOpts; do
			o=$(configVarOf "$o")
			case $v in
			"$o" | "$o"_[a-z]*)
				known=1
				break
				;;
			esac
		done
		case $v in
		STST_SOURCE_[a-z]* | STST_TARGET_[a-z]*) known=1 ;;
		esac
		[ -n "$known" ] || ewarn "Unknown configuration variable $v (typing error?)"
	done
	return 0
}

# configEnvValue <variable> <suffix>: STST_<KEY>_<suffix> wins over
# STST_<KEY>. Prints the value; exit code 1 if neither is set.
configEnvValue() {
	local set val
	eval "set=\${$1_$2+x} val=\${$1_$2-}"
	if [ -z "$set" ]; then
		eval "set=\${$1+x} val=\${$1-}"
	fi
	[ -n "$set" ] || return 1
	printf '%s\n' "$val"
}

# configFromEnv <name>
#
# Definition of a service stack from the environment (rc.conf and conf.d
# as loaded by openrc-run). If fstab holds a line for the stack, its
# options apply and the environment fills the remaining ones (being
# explored, see doc/design.rst).
configFromEnv() {
	local name suffix opts src tgt o var v line fstabOpts
	name=$1
	configIsStackName "$name" || {
		eerror "Invalid stack name '$name' (lowercase letter first; a-z, 0-9, '.', '_', '-')"
		return 1
	}
	suffix=$(configVarSuffix "$name")
	configCheckEnv

	src=$(configEnvValue STST_SOURCE "$suffix") || src=
	tgt=$(configEnvValue STST_TARGET "$suffix") || tgt=
	fstabOpts=
	if line=$(configFstabFind "$name" 2>/dev/null); then
		# shellcheck disable=SC2086
		set -- $line
		src=$1
		tgt=$2
		fstabOpts=$3
		case ,$fstabOpts, in
		*,noauto,*) ;;
		*)
			eerror "Stack $name is managed by mount through fstab; add noauto there to manage it by its service"
			return 1
			;;
		esac
	fi
	if [ -z "$tgt" ]; then
		eerror "Stack $name: a target is required (STST_TARGET or an fstab line)"
		return 1
	fi
	[ -n "$src" ] || src=%stst/$name

	opts=$fstabOpts
	for o in $configOpts; do
		[ "$o" = name ] && continue
		case ,$fstabOpts, in
		*",$o="* | *",$o,"*) continue ;;
		esac
		var=$(configVarOf "$o")
		v=$(configEnvValue "$var" "$suffix") || continue
		case $v in
		*,*)
			eerror "Stack $name: $var must not contain commas (use '|' for lists)"
			return 1
			;;
		esac
		opts=${opts:+$opts,}$o=$v
	done
	case ,$opts, in
	*,name=*) ;;
	*) opts="name=$name${opts:+,$opts}" ;;
	esac
	configParse "$src" "$tgt" "$opts" || return 1
	if [ "$STST_NAME" != "$name" ]; then
		eerror "Stack $name: fstab line has name=$STST_NAME"
		return 1
	fi
	STST_FSTAB_OPTS=$fstabOpts
	STST_MANAGED_BY=openrc
	if [ -n "$fstabOpts" ]; then
		STST_DEFINED_BY='conf.d + fstab (noauto)'
	else
		STST_DEFINED_BY=conf.d
	fi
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
