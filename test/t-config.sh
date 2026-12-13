# shellcheck shell=sh
# STST_* is set by the functions under test.
# shellcheck disable=SC2034,SC2154
#
# lib/stst/config.sh: option string parser, fstab, OpenRC environment
# (rc.conf and conf.d), list values.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore

cfgDir=$(testTmpDir)
STST_CONFDIR=$cfgDir/conf.d
STST_FSTAB=$cfgDir/fstab
STST_RCCONF=$cfgDir/rc.conf
mkdir -p "$STST_CONFDIR"
: >"$STST_FSTAB"

cfgQuiet() {
	"$@" >/dev/null 2>&1
}

# --- configParse -------------------------------------------------------

configParse /store/ks /usr/src 'rw,store=squashfs,upper.opts=size=64m|mode=0700,ovl.opts=xino=off|uuid=off,noauto,x-foo=1,squashfs.opts=-b|1M'
assertEq usr-src "$STST_NAME" "name derived from the mount point"
assertEq /store/ks "$STST_SOURCE" "source"
assertEq /usr/src "$STST_TARGET" "target"
assertEq squashfs "$STST_STORE" "store"
assertEq "size=64m|mode=0700" "$STST_UPPER_OPTS" "list value kept"
assertEq "xino=off|uuid=off" "$STST_OVL_OPTS" "ovl.opts"
assertEq "" "$STST_COMMIT" "unset is empty"
assertEq "name=usr-src,store=squashfs,upper.opts=size=64m|mode=0700,squashfs.opts=-b|1M,ovl.opts=xino=off|uuid=off" \
	"$STST_OPTIONS" "normalised option string"

configParse /s / 'store=squashfs'
assertEq root "$STST_NAME" "name of /"
configParse /s /x 'name=kernel-src,store=squashfs'
assertEq kernel-src "$STST_NAME" "explicit name"

assertStatus 1 "unknown option" cfgQuiet configParse /s /x 'store=squashfs,doesnotexist=1'
assertStatus 1 "option given twice" cfgQuiet configParse /s /x 'store=squashfs,store=erofs'
assertStatus 1 "option of a later stage" cfgQuiet configParse /s /x 'stages=tmpfs:delta:squashfs'
assertStatus 1 "invalid name" cfgQuiet configParse /s /x 'name=Upper'
assertStatus 1 "escaped source" cfgQuiet configParse '/s\040x' /x 'store=squashfs'

# Source: absolute path or %stst/<dir> below STST_STOREDIR.
configParse '%stst/ks' /x 'store=squashfs'
assertEq /var/lib/stst/ks "$STST_SOURCE" "%stst/ resolved with the default"
assertEq '%stst/ks' "$STST_SOURCE_SPEC" "source as written"
STST_STOREDIR=/srv/stst
configParse '%stst/ks' /x 'store=squashfs'
assertEq /srv/stst/ks "$STST_SOURCE" "%stst/ resolved with STST_STOREDIR"
unset STST_STOREDIR
assertStatus 1 "relative source" cfgQuiet configParse stst/ks /x 'store=squashfs'
assertStatus 1 "empty %stst/" cfgQuiet configParse '%stst/' /x 'store=squashfs'
configParse /s /x 'store=squashfs,signal.owner=any'
assertEq any "$STST_SIGNAL_OWNER" "signal.owner"

# configParse resets earlier values.
configParse /s /x 'store=squashfs,keep=3'
configParse /s /x 'store=squashfs'
assertEq "" "$STST_KEEP" "values do not survive the next parse"

# Merging keyed lists.
assertEq "a=1|c=3|b=9|d=4" "$(coreListMerge 'a=1|b=2|c=3' 'b=9|d=4')" "coreListMerge"
assertEq "a=1|b=2" "$(coreListMerge 'a=1|b=2' '')" "coreListMerge without values"
assertEq "b=2|x" "$(coreListMerge 'x|b=2' 'x')" "coreListMerge key without value"
assertEq "x|b=2" "$(coreListMerge '' 'x|b=2')" "coreListMerge without default"
STST_OVL_OPTS='index=on'
assertEq "redirect_dir=off|metacopy=off|index=on" "$(coreOptValue ovl.opts)" "coreOptValue ovl.opts"
unset STST_OVL_OPTS
assertEq "mode=0755" "$(coreOptValue upper.opts)" "coreOptValue upper.opts default"
STST_SQUASHFS_OPTS=
assertEq "" "$(coreOptValue squashfs.opts)" "empty squashfs.opts replaces the default"
unset STST_SQUASHFS_OPTS
assertEq 1 "$(coreOptValue keep)" "coreOptValue scalar default"

# List helpers.
assertEq "-b 1M -x" "$(coreListWords '-b|1M|-x')" "coreListWords"
assertEq "size=1m,mode=0700" "$(coreListCommas 'size=1m|mode=0700')" "coreListCommas"

# --- fstab -------------------------------------------------------------

cat >"$STST_FSTAB" <<'EOT'
# comment
/dev/sda1  /             ext4  defaults  0 1
/store/ks  /usr/src      stst  name=kernel-src,store=squashfs,commit=shutdown 0 0
/store/vl  /var/lib/foo  stst  store=squashfs 0 0
/store/sv  /opt/svc      stst  name=svc,store=squashfs,noauto 0 0
EOT

configFromFstab kernel-src >/dev/null 2>&1 || testFail "fstab by name"
assertEq /usr/src "$STST_TARGET" "target from fstab"
assertEq shutdown "$STST_COMMIT" "commit from fstab"
assertEq mount "$STST_MANAGED_BY" "managed by mount"
assertEq fstab "$STST_DEFINED_BY" "defined by fstab"
assertEq "name=kernel-src,store=squashfs,commit=shutdown" "$STST_FSTAB_OPTS" "raw fstab options"

configFromFstab /var/lib/foo >/dev/null 2>&1 || testFail "fstab by mount point"
assertEq var-lib-foo "$STST_NAME" "name derived in fstab"
assertStatus 1 "unknown fstab stack" cfgQuiet configFromFstab doesnotexist

assertEq "kernel-src svc var-lib-foo" "$(configList | tr '\n' ' ' | sed 's/ $//')" "configList"

# --- OpenRC environment ------------------------------------------------

# cfgEnv <name> <command>...: emulate openrc-run in a subshell.
cfgEnv() {
	(
		cfgName=$1
		shift
		configSourceOpenrc "$cfgName" || exit 1
		"$@"
	)
}

cat >"$STST_RCCONF" <<'EOT'
STST_KEEP=5
STST_COMMIT=manual
EOT
cat >"$STST_CONFDIR/stst" <<'EOT'
STST_COMMIT=shutdown
STST_UPPER_OPTS='size=1g'
STST_UPPER_OPTS_data='size=2g|mode=0700'
EOT
cat >"$STST_CONFDIR/stst.data" <<'EOT'
STST_SOURCE=/store/data
STST_TARGET=/opt/data
STST_STORE=squashfs
EOT

# cfgShow <name> <variable>...: values after configFromEnv, separated by "/".
cfgShow() {
	cfgShowName=$1
	shift
	configFromEnv "$cfgShowName" >/dev/null 2>&1 || return 1
	for cfgShowVar in "$@"; do
		eval "printf '%s/' \"\${$cfgShowVar-}\""
	done
}

assertStatus 0 "service stack from conf.d" cfgQuiet cfgEnv data configFromEnv data
cfgOut=$(cfgEnv data cfgShow data STST_OPTIONS STST_MANAGED_BY)
assertEq "name=data,store=squashfs,upper.opts=size=2g|mode=0700,commit=shutdown,keep=5/openrc/" \
	"$cfgOut" "rc.conf < conf.d/stst < specific key"

# Without STST_SOURCE the source is %stst/<name>; a target is required.
cat >"$STST_CONFDIR/stst.half" <<'EOT'
STST_TARGET=/opt/half
STST_STORE=squashfs
EOT
cfgOut=$(cfgEnv half cfgShow half STST_SOURCE_SPEC STST_SOURCE STST_DEFINED_BY)
assertEq "%stst/half//var/lib/stst/half/conf.d/" "$cfgOut" "default source"
cat >"$STST_CONFDIR/stst.half" <<'EOT'
STST_STORE=squashfs
EOT
assertStatus 1 "service stack without target" cfgQuiet cfgEnv half configFromEnv half

# Commas are not allowed in environment values.
cat >"$STST_CONFDIR/stst.comma" <<'EOT'
STST_SOURCE=/s
STST_TARGET=/c
STST_STORE=squashfs
STST_OVL_OPTS='xino=off,uuid=off'
EOT
assertStatus 1 "comma in environment value" cfgQuiet cfgEnv comma configFromEnv comma

# Unknown STST_* variables are reported.
cat >"$STST_CONFDIR/stst.typo" <<'EOT'
STST_SOURCE=/s
STST_TARGET=/t
STST_STORE=squashfs
STST_UPPPER=tmpfs
EOT
cfgMsg=$(cfgEnv typo configFromEnv typo 2>&1)
case $cfgMsg in
*STST_UPPPER*) ;;
*) testFail "unknown variable not reported: $cfgMsg" ;;
esac

# Service stack completing a noauto fstab line: fstab keys apply,
# conf.d fills the rest.
cat >"$STST_CONFDIR/stst.svc" <<'EOT'
STST_STORE=erofs
STST_KEEP=2
EOT
cfgOut=$(cfgEnv svc cfgShow svc STST_SOURCE STST_TARGET STST_STORE STST_KEEP STST_DEFINED_BY)
assertEq "/store/sv//opt/svc/squashfs/2/conf.d + fstab (noauto)/" "$cfgOut" "noauto line completed by conf.d"

# A stack mounted from fstab without noauto is not a service stack.
printf 'STST_KEEP=2\n' >"$STST_CONFDIR/stst.kernel-src"
assertStatus 1 "service for an fstab stack without noauto" \
	cfgQuiet cfgEnv kernel-src configFromEnv kernel-src
rm -f "$STST_CONFDIR/stst.kernel-src"

assertStatus 1 "invalid service name" cfgQuiet configFromEnv Upper

testDone
