# shellcheck shell=sh
# STST_* is evaluated or set by configLoad.
# shellcheck disable=SC2034,SC2154
#
# lib/stst/config.sh: fstab, /etc/conf.d/stst, /etc/conf.d/stst.<name>,
# defaults, specialisation and keys set twice.
#
# SPDX-License-Identifier: GPL-2.0-only

testLoadCore

cfgDir=$(testTmpDir)
STST_CONFDIR=$cfgDir/conf.d
STST_FSTAB=$cfgDir/fstab
mkdir -p "$STST_CONFDIR"

cfgQuiet() {
	"$@" >/dev/null 2>&1
}

# --- fstab only --------------------------------------------------------

cat >"$STST_FSTAB" <<'EOT'
# comment
/dev/sda1  /           ext4  defaults  0 1
/store/ks  /usr/src    stst  name=kernel-src,store=squashfs,upper.size=64m,ovl.xino=off,ovl.uuid=off,noauto,x-foo=1 0 0
/store/vl  /var/lib/foo stst store=squashfs,commit=shutdown 0 0
EOT

assertStatus 0 "load fstab stack" cfgQuiet configLoad kernel-src
configLoad kernel-src >/dev/null 2>&1
assertEq kernel-src "$STST_NAME" "name"
assertEq /store/ks "$STST_SOURCE" "source from fstab"
assertEq /usr/src "$STST_TARGET" "target from fstab"
assertEq squashfs "$STST_STORE" "store"
assertEq 64m "$STST_UPPER_SIZE" "upper.size"
assertEq "xino=off,uuid=off" "$STST_OVL_OPTS" "ovl.*"
assertEq "" "$STST_COMMIT" "unset is empty"

configLoad var-lib-foo >/dev/null 2>&1 || testFail "name from mount point"
assertEq shutdown "$STST_COMMIT" "commit from fstab"

assertEq "kernel-src var-lib-foo" "$(configList | tr '\n' ' ' | sed 's/ $//')" "configList"

# The environment does not leak through.
STST_KEEP=7
configLoad kernel-src >/dev/null 2>&1
assertEq "" "$STST_KEEP" "environment value is overwritten"

# --- general defaults and specialisation -------------------------------

cat >"$STST_CONFDIR/stst" <<'EOT'
STST_COMMIT=shutdown
STST_UPPER=tmpfs
STST_KEEP=1
STST_KEEP_kernel_src=3
EOT
cat >"$STST_CONFDIR/stst.kernel-src" <<'EOT'
STST_UPPER=none
STST_SQUASHFS_OPTS="-b 1M -no-xattrs"
EOT
assertStatus 0 "conf.d and fstab" cfgQuiet configLoad kernel-src
configLoad kernel-src >/dev/null 2>&1
assertEq shutdown "$STST_COMMIT" "general default"
assertEq none "$STST_UPPER" "stst.<name> specialises"
assertEq 3 "$STST_KEEP" "stack-specific key in stst"
assertEq "-b 1M -no-xattrs" "$STST_SQUASHFS_OPTS" "value with spaces"

configLoad var-lib-foo >/dev/null 2>&1
assertEq 1 "$STST_KEEP" "default for another stack"
assertEq tmpfs "$STST_UPPER" "upper default for another stack"

# fstab specialises a general default.
printf 'STST_STORE=erofs\n' >>"$STST_CONFDIR/stst"
configLoad kernel-src >/dev/null 2>&1
assertEq squashfs "$STST_STORE" "fstab over general default"

# --- keys set by more than one specific source -------------------------

printf 'STST_UPPER_SIZE=128m\n' >>"$STST_CONFDIR/stst.kernel-src"
assertStatus 1 "fstab and stst.<name>" cfgQuiet configLoad kernel-src
cfgMsg=$(configLoad kernel-src 2>&1)
case $cfgMsg in
*UPPER_SIZE*stst.kernel-src*fstab*) ;;
*) testFail "message does not name key and sources: $cfgMsg" ;;
esac
sed -i '/UPPER_SIZE/d' "$STST_CONFDIR/stst.kernel-src"

# Equal values are an error as well.
printf 'STST_UPPER_SIZE=64m\n' >>"$STST_CONFDIR/stst.kernel-src"
assertStatus 1 "same value twice" cfgQuiet configLoad kernel-src
sed -i '/UPPER_SIZE/d' "$STST_CONFDIR/stst.kernel-src"

printf 'STST_UPPER_kernel_src=zram\n' >>"$STST_CONFDIR/stst"
assertStatus 1 "stst (specific) and stst.<name>" cfgQuiet configLoad kernel-src
sed -i '/UPPER_kernel_src/d' "$STST_CONFDIR/stst"

printf 'STST_STORE_kernel_src=erofs\n' >>"$STST_CONFDIR/stst"
assertStatus 1 "stst (specific) and fstab" cfgQuiet configLoad kernel-src
sed -i '/STORE_kernel_src/d' "$STST_CONFDIR/stst"

printf 'STST_COMMIT_kernel_src=manual\nSTST_COMMIT=manual\n' >>"$STST_CONFDIR/stst.kernel-src"
assertStatus 1 "both forms in stst.<name>" cfgQuiet configLoad kernel-src
sed -i '/COMMIT/d' "$STST_CONFDIR/stst.kernel-src"
assertStatus 0 "after cleanup" cfgQuiet configLoad kernel-src

# --- conf.d only -------------------------------------------------------

cat >"$STST_CONFDIR/stst.data" <<'EOT'
STST_SOURCE=/store/data
STST_TARGET=/opt/data
STST_STORE=squashfs
EOT
configLoad data >/dev/null 2>&1 || testFail "conf.d stack"
assertEq /opt/data "$STST_TARGET" "target from conf.d"
case $(configList) in
*data*) ;;
*) testFail "configList does not know conf.d stacks" ;;
esac

# --- error cases -------------------------------------------------------

assertStatus 1 "unknown stack" cfgQuiet configLoad doesnotexist
assertStatus 1 "invalid name" cfgQuiet configLoad Upper
assertStatus 1 "name with slash" cfgQuiet configLoad a/b

printf '/s /x stst name=x,store=squashfs,doesnotexist=1 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "unknown fstab option" cfgQuiet configLoad x
printf '/s /y stst name=y,stages=tmpfs:delta:squashfs 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "option not supported yet" cfgQuiet configLoad y
printf '/s /z stst name=z,squashfs.opts=-b 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "option only in conf.d" cfgQuiet configLoad z
printf '/s /w stst name=kernel-src 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "duplicate fstab line" cfgQuiet configLoad kernel-src

testDone
