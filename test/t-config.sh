# shellcheck shell=sh
# STST_* wertet configLoad aus bzw. setzt es.
# shellcheck disable=SC2034,SC2154
#
# lib/stst/config.sh: fstab, /etc/conf.d/stst, /etc/conf.d/stst.<name>,
# Vorgaben, Spezialisierung und Widersprüche.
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

# --- nur fstab ---------------------------------------------------------

cat >"$STST_FSTAB" <<'EOT'
# Kommentar
/dev/sda1  /           ext4  defaults  0 1
/store/ks  /usr/src    stst  name=kernel-src,store=squashfs,upper.size=64m,ovl.xino=off,ovl.uuid=off,noauto,x-foo=1 0 0
/store/vl  /var/lib/foo stst store=squashfs,commit=shutdown 0 0
EOT

assertStatus 0 "fstab-Stapel laden" cfgQuiet configLoad kernel-src
configLoad kernel-src >/dev/null 2>&1
assertEq kernel-src "$STST_NAME" "Name"
assertEq /store/ks "$STST_SOURCE" "Quelle aus fstab"
assertEq /usr/src "$STST_TARGET" "Ziel aus fstab"
assertEq squashfs "$STST_STORE" "store"
assertEq 64m "$STST_UPPER_SIZE" "upper.size"
assertEq "xino=off,uuid=off" "$STST_OVL_OPTS" "ovl.*"
assertEq "" "$STST_COMMIT" "nicht gesetzt ist leer"

configLoad var-lib-foo >/dev/null 2>&1 || testFail "Name aus Mountpoint"
assertEq shutdown "$STST_COMMIT" "commit aus fstab"

assertEq "kernel-src var-lib-foo" "$(configList | tr '\n' ' ' | sed 's/ $//')" "configList"

# Umgebung schlägt nicht durch.
STST_KEEP=7
configLoad kernel-src >/dev/null 2>&1
assertEq "" "$STST_KEEP" "Umgebungswert wird überschrieben"

# --- allgemeine Vorgaben und Spezialisierung ---------------------------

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
assertStatus 0 "conf.d und fstab" cfgQuiet configLoad kernel-src
configLoad kernel-src >/dev/null 2>&1
assertEq shutdown "$STST_COMMIT" "allgemeine Vorgabe"
assertEq none "$STST_UPPER" "stst.<name> spezialisiert"
assertEq 3 "$STST_KEEP" "stapelspezifischer Schlüssel in stst"
assertEq "-b 1M -no-xattrs" "$STST_SQUASHFS_OPTS" "Wert mit Leerzeichen"

configLoad var-lib-foo >/dev/null 2>&1
assertEq 1 "$STST_KEEP" "Vorgabe für anderen Stapel"
assertEq tmpfs "$STST_UPPER" "Vorgabe upper für anderen Stapel"

# fstab spezialisiert eine allgemeine Vorgabe.
printf 'STST_STORE=erofs\n' >>"$STST_CONFDIR/stst"
configLoad kernel-src >/dev/null 2>&1
assertEq squashfs "$STST_STORE" "fstab vor allgemeiner Vorgabe"

# --- Widersprüche zwischen spezifischen Quellen ------------------------

printf 'STST_UPPER_SIZE=128m\n' >>"$STST_CONFDIR/stst.kernel-src"
assertStatus 1 "fstab und stst.<name>" cfgQuiet configLoad kernel-src
cfgMsg=$(configLoad kernel-src 2>&1)
case $cfgMsg in
*UPPER_SIZE*stst.kernel-src*fstab*) ;;
*) testFail "Meldung nennt Schlüssel und Quellen nicht: $cfgMsg" ;;
esac
sed -i '/UPPER_SIZE/d' "$STST_CONFDIR/stst.kernel-src"

printf 'STST_UPPER_kernel_src=zram\n' >>"$STST_CONFDIR/stst"
assertStatus 1 "stst (spezifisch) und stst.<name>" cfgQuiet configLoad kernel-src
sed -i '/UPPER_kernel_src/d' "$STST_CONFDIR/stst"

printf 'STST_STORE_kernel_src=erofs\n' >>"$STST_CONFDIR/stst"
assertStatus 1 "stst (spezifisch) und fstab" cfgQuiet configLoad kernel-src
sed -i '/STORE_kernel_src/d' "$STST_CONFDIR/stst"
assertStatus 0 "nach Bereinigung" cfgQuiet configLoad kernel-src

# --- nur conf.d --------------------------------------------------------

cat >"$STST_CONFDIR/stst.data" <<'EOT'
STST_SOURCE=/store/data
STST_TARGET=/opt/data
STST_STORE=squashfs
EOT
configLoad data >/dev/null 2>&1 || testFail "conf.d-Stapel"
assertEq /opt/data "$STST_TARGET" "Ziel aus conf.d"
case $(configList) in
*data*) ;;
*) testFail "configList kennt conf.d-Stapel nicht" ;;
esac

# --- Fehlerfälle -------------------------------------------------------

assertStatus 1 "unbekannter Stapel" cfgQuiet configLoad gibtsnicht
assertStatus 1 "ungültiger Name" cfgQuiet configLoad Gross
assertStatus 1 "Name mit Schrägstrich" cfgQuiet configLoad a/b

printf '/s /x stst name=x,store=squashfs,gibtsnicht=1 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "unbekannte fstab-Option" cfgQuiet configLoad x
printf '/s /y stst name=y,stages=tmpfs:delta:squashfs 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "noch nicht unterstützte Option" cfgQuiet configLoad y
printf '/s /z stst name=z,squashfs.opts=-b 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "Option nur in conf.d" cfgQuiet configLoad z
printf '/s /w stst name=kernel-src 0 0\n' >>"$STST_FSTAB"
assertStatus 1 "doppelte fstab-Zeile" cfgQuiet configLoad kernel-src

testDone
