# shellcheck shell=sh
# The variables are used by the other parts of the library.
# shellcheck disable=SC2034
#
# stst - all defaults in one place
#
# Changing a default here changes it everywhere. Options that influence
# the running system or the persistent data are always written by
# "stst export-as", so that an exported installation keeps working when a
# default changes later (see doc/design.rst, "Defaults").
#
# SPDX-License-Identifier: GPL-2.0-only

# --- Global settings (environment, rc.conf, /etc/conf.d/stst) -----------

ststDefRun=/run/stst              # STST_RUN: runtime records, upper, ...
ststDefStoredir=/var/lib/stst     # STST_STOREDIR: meaning of %stst/
ststDefRunsize=128m               # STST_RUNSIZE: tmpfs at /run if missing

# --- Options of a stack ---------------------------------------------------
#
# ststDefTable: <option> <default> <export>
#   default  "-" means none or derived from name and target
#   export   always:  written by export-as even if not set
#            ifset:   written only if set (display only, or derived from
#                     name and target by a rule that does not change)
#
# The keyed lists upper.opts and ovl.opts (key=value elements) are merged
# key by key with their default, like mount merges its options; the value
# of the admin wins. squashfs.opts is a list of arguments without keys: a
# value that is set, also an empty one, replaces the default.

ststDefTable='
store          -                                     always
upper          tmpfs                                 always
upper.opts     mode=0755                             always
upper.path     -                                     ifset
lower          -                                     ifset
mode           stacked                               always
commit         shutdown                              always
commit.fs      one                                   always
keep           1                                     always
gc             auto                                  always
validate       build                                 always
onerror        ro                                    always
busy           proc                                  always
hookdir        /etc/stst/hooks                       always
ptr            symlink                               always
squashfs.comp  xz                                    always
squashfs.opts  -                                     always
delta.format   squashfs                              always
fold.checksum  auto                                  always
fsck           auto                                  always
ovl.opts       redirect_dir=off|metacopy=off|index=off  always
signal.owner   root                                  always
progress       auto                                  ifset
'

# ststDef_<option> (dots as underscores) holds the default of an option,
# empty if there is none; ststDefExported lists the options exported
# always.
ststDefExported=
while read -r ststDefOpt ststDefVal ststDefClass; do
	[ -n "$ststDefOpt" ] || continue
	[ "$ststDefVal" = - ] && ststDefVal=
	eval "ststDef_$(printf '%s' "$ststDefOpt" | tr . _)=\$ststDefVal"
	[ "$ststDefClass" = always ] &&
		ststDefExported="$ststDefExported $ststDefOpt"
done <<EOT
$ststDefTable
EOT
unset ststDefOpt ststDefVal ststDefClass
