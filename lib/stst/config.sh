# shellcheck shell=sh
#
# stst – Konfiguration aus fstab und /etc/conf.d
#
# Ein Stapel wird beschrieben durch:
#
#   /etc/conf.d/stst            allgemeine Vorgaben (STST_<KEY>) und
#                               stapelspezifische Werte (STST_<KEY>_<name>)
#   /etc/conf.d/stst.<name>     stapelspezifische Werte (STST_<KEY>)
#   fstab, Typ "stst"           stapelspezifische Werte (Optionen)
#
# Regeln (doc/design.rst, Abschnitt "conf.d"):
#
#   * Allgemeine Vorgaben gelten, solange keine spezifische Quelle den
#     Schlüssel setzt.
#   * Spezifische Quellen sind: STST_<KEY>_<name> in conf.d/stst,
#     conf.d/stst.<name> und die fstab-Zeile. Setzen zwei davon denselben
#     Schlüssel, ist das ein Fehler ("beißen").
#
# <name> wird in Variablennamen mit "_" statt aller Zeichen außer
# Buchstaben und Ziffern geschrieben: kernel-src -> STST_UPPER_kernel_src.
# Stapelnamen beginnen mit einem Kleinbuchstaben; damit kann der
# Namensteil nie mit einem Schlüssel wie UPPER_SIZE verwechselt werden.
#
# Ergebnis von configLoad: STST_NAME und alle STST_<KEY>; nicht gesetzte
# Schlüssel sind leer. Danach übernimmt stackSetup.
#
# SPDX-License-Identifier: GPL-2.0-only

# Schlüssel, die eine Konfiguration setzen darf.
configKeys='SOURCE TARGET STORE UPPER UPPER_SIZE UPPER_PATH LOWER MODE COMMIT'
configKeys="$configKeys KEEP GC VALIDATE PTR ONERROR RUN SQUASHFS_COMP"
configKeys="$configKeys SQUASHFS_OPTS OVL_OPTS"

# fstab-Optionen, die mount(8) gehören und von stst ignoriert werden.
configMountOpts='defaults auto noauto nofail _netdev user nouser users'

# Optionen aus dem Design, die das Fundament noch nicht umsetzt.
configLaterOpts='stages checkpoint fold.max clone'

# configIsStackName <name>
configIsStackName() {
	case $1 in
	'' | [!a-z]* | *[!a-z0-9._-]*) return 1 ;;
	esac
	return 0
}

# configVarSuffix <name>: Namensteil für Variablennamen.
configVarSuffix() {
	printf '%s\n' "$1" | tr -c 'a-zA-Z0-9\n' '_'
}

# configSplitOpts <optionen>: kommagetrennte Optionen, je eine Zeile.
configSplitOpts() {
	printf '%s\n' "$1" | tr ',' '\n'
}

# configOptName <optionen>: Wert von name= oder leer.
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

# configReadFile <datei> [<suffix>]
#
# Liest ein conf.d-Fragment in einer Subshell und gibt für jeden gesetzten
# Schlüssel eine Zeile "<KEY>=<wert>" aus. Mit <suffix> zusätzlich die
# stapelspezifischen Werte STST_<KEY>_<suffix> als "@<KEY>=<wert>".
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
			# shellcheck disable=SC2154 # per eval gesetzt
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
# Sucht in der fstab die stst-Zeile des Stapels (name= oder aus dem
# Mountpoint abgeleitet) und gibt sie als "<quelle> <ziel> <optionen>"
# aus. Exit-Code 1, wenn es keine gibt; 2 bei mehreren.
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

# configFstabValues <quelle> <ziel> <optionen>
#
# Gibt die fstab-Werte als "<KEY>=<wert>" aus. Unbekannte Optionen sind
# ein Fehler; ovl.*-Optionen werden zu OVL_OPTS zusammengefasst.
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
# Setzt STST_NAME und STST_<KEY> für den Stapel <name> und meldet
# Widersprüche zwischen spezifischen Quellen als Fehler.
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
		# Felder bewusst zerlegen.
		# shellcheck disable=SC2086
		fstab=$(configFstabValues $line) || return 1
		;;
	1) ;;
	*) return 1 ;;
	esac
	# Bekannt ist ein Stapel nur durch eine spezifische Quelle.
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
	# shellcheck disable=SC2034 # wertet stackSetup aus
	STST_NAME=$name
	for k in $configKeys; do
		src=
		v=
		# Allgemeine Vorgabe.
		if configPick "$general" "$k"; then
			v=$configPicked
		fi
		# Spezifische Quellen: höchstens eine.
		if configPick "$general" "@$k"; then
			src="$dir/stst (STST_${k}_$suffix)"
			v=$configPicked
		fi
		for configSrc in "special:$dir/stst.$name" "fstab:${STST_FSTAB:-/etc/fstab}"; do
			case $configSrc in
			special:*) configPick "$special" "$k" || configPick "$special" "@$k" || continue ;;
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

# configPick <werte> <key>: Wert des Schlüssels nach configPicked.
# Erfolgreich, wenn der Schlüssel in <werte> vorkommt (letzter gilt).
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

# configList: Namen aller Stapel aus fstab und conf.d, je eine Zeile.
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
