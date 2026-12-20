#!/usr/bin/env bash
# build_files/11-gamescope-caps.sh with stubbed setcap and getcap (no root, no xattrs): the capability is set and verified when gamescope is installed, nothing happens
# when it is not, and a failing setcap or an empty getcap fails the step. Needs: bash. Run: tests/image/gamescope-caps.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
pass=0
failn=0
check() { # description, command...
	local d=$1
	shift
	if "$@"; then pass=$((pass + 1)); echo "ok   $d"; else failn=$((failn + 1)); echo "FAIL $d"; fi
}
printf '#!/bin/sh\necho "$@" >"%s/setcap.args"\n' "$root" >"$root/fake-setcap"
printf '#!/bin/sh\necho "$1 cap_sys_nice=ep"\n' >"$root/fake-getcap"
printf '#!/bin/sh\nexit 1\n' >"$root/fake-fail"
printf '#!/bin/sh\necho\n' >"$root/fake-getcap-empty"
chmod +x "$root"/fake-*
cp /bin/true "$root/gamescope"
step() { # extra env assignments
	rm -f "$root/setcap.args"
	(env GAMESCOPE_BIN="$root/gamescope" GAMESCOPE_SETCAP="$root/fake-setcap" GAMESCOPE_GETCAP="$root/fake-getcap" "$@" bash "$here/build_files/11-gamescope-caps.sh") >"$root/run" 2>&1
	rc=$?
}

step
check "installed: cap_sys_nice+ep is set on the binary and getcap shows it" bash -c "[ $rc = 0 ] && [ \"\$(cat '$root/setcap.args')\" = 'cap_sys_nice+ep $root/gamescope' ] && grep -q 'gamescope: .*cap_sys_nice' '$root/run'"
step GAMESCOPE_BIN="$root/absent"
check "not installed: nothing is set and the step succeeds" bash -c "[ $rc = 0 ] && [ ! -e '$root/setcap.args' ] && grep -q 'not installed' '$root/run'"
step GAMESCOPE_SETCAP="$root/fake-fail"
check "installed and setcap fails: the step fails with a message" bash -c "[ $rc != 0 ] && grep -q 'setcap failed' '$root/run'"
step GAMESCOPE_GETCAP="$root/fake-getcap-empty"
check "installed and the capability is not visible afterwards: the step fails" bash -c "[ $rc != 0 ] && grep -q 'no CAP_SYS_NICE' '$root/run'"
check "build.sh runs the step after the binaries step" bash -c "grep -n '/ctx/1[01]-' '$here/build_files/build.sh' | sed 's/.*ctx.//' | tr '\n' ' ' | grep -q '^10-binaries.sh 11-gamescope-caps.sh '"
echo
echo "$pass passed, $failn failed"
[ "$failn" = 0 ]
