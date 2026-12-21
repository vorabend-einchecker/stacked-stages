# shellcheck shell=sh
# The variables are evaluated by the init script.
# shellcheck disable=SC2034,SC2154
#
# Stacks managed by OpenRC: openrc/stst.initd without OpenRC. The test sources
# rc.conf and conf.d like openrc-run does, sources the init script and
# calls its functions. Needs root.
#
# SPDX-License-Identifier: GPL-2.0-only

testRequire mksquashfs unsquashfs
testRequireRoot
testLoadCore

orBase=$(testTmpDir)
STST_CONFDIR=$orBase/conf.d
STST_FSTAB=$orBase/fstab
STST_RCCONF=$orBase/rc.conf
STST_RUN=$orBase/run
mkdir -p "$STST_CONFDIR" "$orBase/target"
: >"$STST_FSTAB"
printf 'STST_UPPER_OPTS=size=16m\n' >"$STST_RCCONF"
cat >"$STST_CONFDIR/stst.svc" <<EOT
STST_SOURCE=$orBase/store
STST_TARGET=$orBase/target
STST_STORE=squashfs
STST_COMMIT=manual
STST_SQUASHFS_OPTS='-force-uid|root|-force-gid|root'
EOT

# svc <command>: run a command of the service stst.svc in a fresh subshell,
# like rc-service would.
svc() {
	(
		configSourceOpenrc svc || exit 1
		RC_SVCNAME=${orSvcName:-stst.svc}
		# shellcheck source=../openrc/stst.initd
		. "$TEST_TOPDIR/openrc/stst.initd"
		"$1"
	)
}

svcQuiet() {
	svc "$@" >/dev/null 2>&1
}

# orInfo <field>
orInfo() {
	svc info 2>/dev/null | sed -n "s/^$1 *//p"
}

# Every extra command carries a help text.
(
	RC_SVCNAME=stst.svc
	# shellcheck source=../openrc/stst.initd
	. "$TEST_TOPDIR/openrc/stst.initd"
	for orCmd in $extra_commands $extra_started_commands; do
		eval "orDesc=\${description_$orCmd-}"
		[ -n "$orDesc" ] || {
			printf '  ERROR: no description_%s\n' "$orCmd" >&2
			exit 1
		}
	done
) || testFail "missing help texts"

echo A >"$orBase/target/file"
assertStatus 0 "init" svcQuiet init
assertEq 00001 "$(orInfo current)" "current after init"
assertEq openrc "$(orInfo managed-by)" "managed by OpenRC"
assertEq conf.d "$(orInfo defined-by)" "defined by conf.d"

assertStatus 0 "start" svcQuiet start
assertEq "overlay stst:svc@00001" "$(coreTopMount "$orBase/target")" "mounted by the service"
case $(cat "$STST_RUN/svc/stack") in
*managed-by=openrc*upper.opts=size=16m*) ;;
*) testFail "runtime record of the service: $(cat "$STST_RUN/svc/stack")" ;;
esac

echo B >"$orBase/target/file"
assertStatus 0 "commit" svcQuiet commit
assertEq 00002 "$(orInfo current)" "commit"
assertStatus 0 "commit_force" svcQuiet commit_force
assertEq 00003 "$(orInfo current)" "commit_force"

echo C >"$orBase/target/file"
assertStatus 0 "discard" svcQuiet discard
assertEq B "$(cat "$orBase/target/file")" "discard"

# A changed configuration does not affect the mounted stack.
# Without STST_COMMIT, the default commits.
sed -i '/^STST_COMMIT=/d' "$STST_CONFDIR/stst.svc"
echo D >"$orBase/target/file"
assertStatus 0 "stop" svcQuiet stop
assertEq 00003 "$(orInfo current)" "stop uses the mounted definition (commit=manual)"
[ -e "$STST_RUN/svc/stack" ] && testFail "runtime record left after stop"

# With the new configuration, stop commits.
assertStatus 0 "start again" svcQuiet start
echo E >"$orBase/target/file"
assertStatus 0 "stop with commit" svcQuiet stop
assertEq 00004 "$(orInfo current)" "default commit=shutdown at stop"

assertStatus 0 "validate" svcQuiet validate
assertStatus 0 "gc" svcQuiet gc

orSvcName=stst
assertStatus 1 "service without stack name" svcQuiet start
unset orSvcName

# stst-shutdown: the stacks managed by mount, and as a fallback those
# managed by OpenRC whose service did not unmount them.
assertStatus 0 "start for shutdown test" svcQuiet start
mkdir -p "$orBase/mtarget"
echo M >"$orBase/mtarget/file"
(
	configParse "$orBase/mstore" "$orBase/mtarget" \
		"name=mst,store=squashfs,commit=shutdown,squashfs.opts=-force-uid|root|-force-gid|root" &&
		stackSetup && stackInit && stackMount
) >/dev/null 2>&1 || testFail "mount-managed stack for the shutdown test"
echo N >"$orBase/mtarget/file"
echo F >"$orBase/target/file"

# shutdown <RC_GOINGDOWN>
shutdown() {
	(
		RC_SVCNAME=stst-shutdown
		RC_GOINGDOWN=$1
		# shellcheck source=../openrc/stst-shutdown.initd
		. "$TEST_TOPDIR/openrc/stst-shutdown.initd"
		# From OpenRC's functions.sh.
		yesno() {
			case $1 in
			[Yy][Ee][Ss]) return 0 ;;
			esac
			return 1
		}
		start
	)
}
# Must fail: OpenRC skips a started service at shutdown.
assertStatus 1 "stst-shutdown without going down" shutdown NO
assertStatus 1 "stst-shutdown without RC_GOINGDOWN" shutdown ''
stackFindMounted mst >/dev/null || testFail "stst-shutdown unmounted without going down"
orOut=$(shutdown YES 2>&1) || testFail "stst-shutdown: $orOut"
stackFindMounted mst >/dev/null && testFail "stst-shutdown left the stack mounted"
stackFindMounted svc >/dev/null && testFail "stst-shutdown left the stack managed by OpenRC mounted"
case $orOut in
*'svc is still mounted'*) ;;
*) testFail "stst-shutdown: no message about the fallback: $orOut" ;;
esac
case $orOut in
*'mst is still mounted'*) testFail "stst-shutdown: fallback reported for a stack managed by mount" ;;
esac
assertEq 00005 "$(orInfo current)" "stst-shutdown committed the stack managed by OpenRC"
assertEq gen/00002.sqfs "$(readlink "$orBase/mstore/current")" "stst-shutdown committed"

# Swap files are switched off by the last stst service, and only files.
STST_ETC=$orBase/etc
STST_SWAPS=$orBase/swaps
mkdir -p "$STST_ETC/init.d" "$STST_ETC/runlevels/shutdown"
printf '#!/bin/sh\necho "$*" >>"%s/swapcalls"\n' "$orBase" >"$STST_ETC/init.d/swap"
chmod +x "$STST_ETC/init.d/swap"

# orSwap <type>: shut down with an active swap of this type, print the calls
orSwap() {
	printf 'Filename\tType\tSize\tUsed\tPriority\n/x\t%s\t9\t0\t-1\n' "$1" >"$STST_SWAPS"
	: >"$orBase/swapcalls"
	shutdown YES >/dev/null 2>&1 || testFail "stst-shutdown with swap ($1)"
	cat "$orBase/swapcalls"
}
assertEq '--quiet --nodeps stop' "$(orSwap file)" "swap file, stst-shutdown is the last service"
assertEq '' "$(orSwap partition)" "swap partition left alone"
: >"$STST_ETC/runlevels/shutdown/stst-checkpoint"
assertEq '' "$(orSwap file)" "swap file, stst-checkpoint comes later"
rm "$STST_ETC/runlevels/shutdown/stst-checkpoint" "$STST_ETC/init.d/swap"
assertEq '' "$(orSwap file)" "swap file without the service swap"

for orDep in stst-shutdown stst-checkpoint; do
	grep -q '^	want swap$' "$TEST_TOPDIR/openrc/$orDep.initd" ||
		testFail "$orDep: swap would be stopped before it"
done

testDone
