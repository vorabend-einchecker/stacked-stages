# shellcheck shell=sh
#
# stst – Stacked Stages
# Kern: Meldungen, Fehlerinjektion, Plugin-Dispatcher.
#
# SPDX-License-Identifier: GPL-2.0-only
#
# Diese Datei wird per "." eingebunden und setzt nichts voraus außer
# STST_LIBDIR (Verzeichnis dieser Datei). Sie ist POSIX-sh und läuft
# unter busybox ash und dash.

# shellcheck disable=SC2034 # wird von sbin/stst verwendet
STST_VERSION='0.0.0-dev'

# Name des laufenden Frontends für Meldungen; setzt sbin/stst.
ststProg=${ststProg:-stst}

# Aktive Plugins je Art; setzt später die Konfiguration.
storePlugin=${storePlugin:-}
upperPlugin=${upperPlugin:-}
ptrPlugin=${ptrPlugin:-}

coreLog() {
	printf '%s: %s\n' "$ststProg" "$*" >&2
}

coreDie() {
	coreLog "$*"
	exit 1
}

# faultPoint <schritt>
#
# Fehlerinjektion für Tests. Stimmt STST_FAULT mit <schritt> überein,
# bricht der Prozess hier hart ab (Exit-Code 99), ohne aufzuräumen. So
# lässt sich jede Zeile der Absturzanalyse als Testfall abbilden.
faultPoint() {
	if [ -n "${STST_FAULT:-}" ] && [ "$STST_FAULT" = "$1" ]; then
		coreLog "Fehlerinjektion bei '$1'"
		exit 99
	fi
}

# coreIsName <wert>
#
# Erfolgreich, wenn <wert> ein gültiger Plugin- bzw. Operationsname ist:
# nicht leer, nur Buchstaben und Ziffern, beginnt mit einem Buchstaben.
coreIsName() {
	case $1 in
	'' | [!a-zA-Z]* | *[!a-zA-Z0-9]*) return 1 ;;
	esac
	return 0
}

# pluginLoad <art> <name>
#
# Bindet lib/stst/<art>/<name>.sh ein, falls dessen Funktionen noch
# nicht bekannt sind. Als Marker dient die Funktion <art>_<name>_caps,
# die jedes Plugin bereitstellen muss.
pluginLoad() {
	coreIsName "$1" || coreDie "ungültige Plugin-Art: '$1'"
	coreIsName "$2" || coreDie "ungültiger Plugin-Name: '$2'"
	if command -v "$1_$2_caps" >/dev/null 2>&1; then
		return 0
	fi
	pluginFile=$STST_LIBDIR/$1/$2.sh
	[ -r "$pluginFile" ] || coreDie "Plugin nicht gefunden: $1/$2"
	# shellcheck disable=SC1090
	. "$pluginFile"
	command -v "$1_$2_caps" >/dev/null 2>&1 ||
		coreDie "Plugin $1/$2 definiert $1_$2_caps nicht"
}

# pluginCall <art> <name> <operation> [<argumente>...]
#
# Ruft <art>_<name>_<operation> mit den übrigen Argumenten auf und gibt
# dessen Exit-Code zurück.
pluginCall() {
	pluginLoad "$1" "$2"
	coreIsName "$3" || coreDie "ungültige Operation: '$3'"
	pluginFunc=$1_$2_$3
	command -v "$pluginFunc" >/dev/null 2>&1 ||
		coreDie "Plugin $1/$2 kennt die Operation '$3' nicht"
	shift 3
	"$pluginFunc" "$@"
}

storeCall() {
	[ -n "$storePlugin" ] || coreDie "kein Store-Plugin gesetzt"
	pluginCall store "$storePlugin" "$@"
}

upperCall() {
	[ -n "$upperPlugin" ] || coreDie "kein Upper-Plugin gesetzt"
	pluginCall upper "$upperPlugin" "$@"
}

ptrCall() {
	[ -n "$ptrPlugin" ] || coreDie "kein Zeiger-Plugin gesetzt"
	pluginCall ptr "$ptrPlugin" "$@"
}
