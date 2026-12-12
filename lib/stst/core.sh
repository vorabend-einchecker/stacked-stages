# shellcheck shell=sh
#
# stst – Stacked Stages
# Kern: Meldungen, Fehlerinjektion, Plugin-Dispatcher, Generationen und
# Transaktionen.
#
# SPDX-License-Identifier: GPL-2.0-only
#
# Diese Datei wird per "." eingebunden und setzt nichts voraus außer
# STST_LIBDIR (Verzeichnis dieser Datei). Sie ist POSIX-sh plus "local"
# und läuft unter busybox ash und dash.

# shellcheck disable=SC2034 # wird von sbin/stst verwendet
STST_VERSION='0.0.0-dev'

# Name des laufenden Frontends für Meldungen; setzt sbin/stst.
ststProg=${ststProg:-stst}

# Aktive Plugins je Art; setzt später die Konfiguration.
storePlugin=${storePlugin:-}
upperPlugin=${upperPlugin:-}
ptrPlugin=${ptrPlugin:-}

# Beschreibung des aktuellen Stapels; setzt später die Konfiguration.
stackName=${stackName:-}
stackStore=${stackStore:-}

coreLog() {
	printf '%s: %s\n' "$ststProg" "$*" >&2
}

coreDie() {
	coreLog "$*"
	exit 1
}

# --- Meldungen ----------------------------------------------------------
#
# Der Kern meldet jede Stufe wie ein OpenRC-Script mit ebegin/eend,
# einfo, ewarn, eerror, eindent und eoutdent. Unter openrc-run sind diese
# Funktionen vorhanden. Sonst wird die Funktionsbibliothek von OpenRC
# eingebunden; STST_FUNCTIONS gibt sie explizit vor, "none" erzwingt die
# schlichte Ersatzausgabe (für Tests).

# Die Ersatzfunktionen werden erst beim Aufruf definiert.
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
		if [ -r "$f" ]; then
			# shellcheck disable=SC1090
			. "$f"
			command -v ebegin >/dev/null 2>&1 && return 0
		fi
	done
	coreMsgFallback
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

# --- Plugins ------------------------------------------------------------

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

# --- Generationsnummern -------------------------------------------------
#
# Generationen heißen fünfstellig dezimal (00043). Für Arithmetik werden
# führende Nullen entfernt, weil Shells "010" als Oktalzahl lesen.

# coreGenIsId <wert>: fünfstellige Generationskennung?
coreGenIsId() {
	case $1 in
	[0-9][0-9][0-9][0-9][0-9]) return 0 ;;
	esac
	return 1
}

# coreGenNum <kennung>: Zahlenwert ohne führende Nullen ausgeben.
coreGenNum() {
	local n
	n=${1#"${1%%[!0]*}"}
	printf '%s\n' "${n:-0}"
}

# coreGenId <zahl>: fünfstellige Kennung ausgeben.
coreGenId() {
	printf '%05d\n' "$(coreGenNum "$1")"
}

# coreGenNext: nächste freie Kennung (größte vorhandene + 1), dabei
# zählen auch unversiegelte Generationen.
coreGenNext() {
	local max g n
	max=0
	for g in $(storeCall genList) $(storeCall genParts); do
		n=$(coreGenNum "$g")
		[ "$n" -gt "$max" ] && max=$n
	done
	coreGenId $((max + 1))
}

# corePtrGet <name>: Ziel eines Zeigers ausgeben, nur wenn es eine
# versiegelte Generation ist. Sonst Exit-Code 1 und keine Ausgabe.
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

# --- Transaktionen ------------------------------------------------------

# coreCommit <sicht>
#
# Baut aus der gemergten Sicht eine neue Generation, versiegelt sie und
# setzt die Zeiger (siehe doc/design.rst, Abschnitt "Commit"). Jeder
# Schritt wird gemeldet; ein Fehler bricht ab, ohne gültige Zustände zu
# berühren. Die Fehlerinjektionspunkte tragen die Namen der Schritte.
coreCommit() {
	local view cur new rc
	view=$1
	cur=$(corePtrGet current) || cur=
	new=$(coreGenNext) || return 1

	ebegin "Building generation $new"
	storeCall genBuild "$view" "$new"
	eend $? || return 1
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

	if [ "${STST_VALIDATE:-build}" = build ]; then
		coreValidate "$new" || return 1
	else
		faultPoint commitValid
		if [ "${STST_GC:-auto}" = auto ]; then
			coreGc || return 1
		fi
	fi
	return 0
}

# coreValidate [<gen>]
#
# Setzt valid auf <gen> (Default: current) und räumt gemäß STST_GC auf.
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
	if [ "${STST_GC:-auto}" = auto ]; then
		coreGc || return 1
	fi
	return 0
}

# coreGc
#
# Behält current, valid und die keep-1 nächstälteren Generationen unter
# current. Entfernt alles andere: ältere Generationen, verwaiste neuere
# (abgebrochene Commits) und unversiegelte Reste. Ist current nicht
# auflösbar, werden nur unversiegelte Reste entfernt.
coreGc() {
	local keep cur valid g n curNum older rc
	keep=${STST_KEEP:-1}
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
	# Ältere Generationen absteigend durchgehen, die ersten keep-1 bleiben.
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
	# Zeiger auf entfernte Generationen entfernen.
	if ptrCall get "$stackStore" previous >/dev/null &&
		! corePtrGet previous >/dev/null; then
		ptrCall del "$stackStore" previous || rc=1
	fi
	eend $rc
}

# --- Mount-Tabelle ------------------------------------------------------
#
# Auswertung von /proc/self/mountinfo. Mountpoints mit Leerzeichen
# (dort als \040 kodiert) werden nicht unterstützt.

# coreMountsAt <pfad>
#
# Gibt für jeden Mount an <pfad> eine Zeile "<typ> <quelle>" aus, in der
# Reihenfolge der Mount-Tabelle (unterster zuerst).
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

# coreTopMount <pfad>: oberster Mount an <pfad> als "<typ> <quelle>".
coreTopMount() {
	coreMountsAt "$1" | tail -n 1
}

# coreIsMountType <pfad> <typ>: Ist der oberste Mount an <pfad> vom Typ?
coreIsMountType() {
	local top
	top=$(coreTopMount "$1")
	[ "${top%% *}" = "$2" ]
}
