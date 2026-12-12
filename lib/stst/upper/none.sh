# shellcheck shell=sh
#
# stst - upper plugin "none"
#
# No working stage: the stack is the generation itself, read-only. There
# is nothing to commit.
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
