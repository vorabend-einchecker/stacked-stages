# shellcheck shell=sh
# The variables are used by the other parts of the library.
# shellcheck disable=SC2034
#
# stst - all defaults in one place
#
# Changing a default here changes it everywhere. Options whose default
# leaves a trace in persistent data are always written by "stst export-as",
# so that an installation keeps working when a default changes later
# (see doc/design.rst, "Defaults").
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
#   export   persistent: written by export-as even if not set
#            volatile:   written only if set

ststDefTable='
store          -                persistent
upper          tmpfs            persistent
upper.opts     -                volatile
upper.path     -                volatile
lower          -                volatile
mode           sealed           persistent
commit         manual           persistent
keep           1                persistent
gc             auto             persistent
validate       build            persistent
onerror        ro               volatile
hookdir        /etc/stst/hooks  persistent
ptr            symlink          persistent
squashfs.comp  xz               persistent
squashfs.opts  -                persistent
ovl.opts       -                volatile
signal.owner   root             persistent
progress       auto             volatile
'

# ststDef_<option> (dots as underscores) holds the default of an option,
# empty if there is none; ststDefExported lists the persistent options.
ststDefExported=
while read -r ststDefOpt ststDefVal ststDefClass; do
	[ -n "$ststDefOpt" ] || continue
	[ "$ststDefVal" = - ] && ststDefVal=
	eval "ststDef_$(printf '%s' "$ststDefOpt" | tr . _)=\$ststDefVal"
	[ "$ststDefClass" = persistent ] &&
		ststDefExported="$ststDefExported $ststDefOpt"
done <<EOT
$ststDefTable
EOT
unset ststDefOpt ststDefVal ststDefClass
