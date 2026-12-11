# shellcheck shell=sh
#
# stst – Upper-Plugin "none"
#
# Keine Arbeitsschicht: Der Stapel ist die Generation selbst, read-only.
# Es gibt nichts zu committen.
#
# SPDX-License-Identifier: GPL-2.0-only

upper_none_caps() {
	echo none
}

upper_none_describe() {
	echo none
}

upper_none_mount() {
	return 0
}

upper_none_isEmpty() {
	return 0
}

upper_none_discard() {
	return 0
}
