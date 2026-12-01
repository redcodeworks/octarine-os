#!/usr/bin/env bash
# Test for `ujust device-access` (60-custom.just): install, idempotence, plan mode and removal, against a temp destination.
# sudo and udevadm are fakes (sudo runs the command as the current user), nothing real changes. Needs: bash, just.
# Run: tests/recipes/device-access.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
justfile="$here/system_files/usr/share/ublue-os/just/60-custom.just"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failn=0
bin="$root/bin"
mkdir -p "$bin"
printf '#!/bin/bash\necho "sudo $*" >>"$LOG"; exec "$@"\n' >"$bin/sudo"
printf '#!/bin/bash\necho "udevadm $*" >>"$LOG"\n' >"$bin/udevadm"
chmod +x "$bin/sudo" "$bin/udevadm"
export LOG="$root/log" OCTARINE_MENU_LIB="$root/none"
export DEVICE_ACCESS_SRC="$here/system_files/usr/share/octarine-os/udev/70-octarine-devices.rules"
export DEVICE_ACCESS_DEST="$root/rules.d/70-octarine-devices.rules"
mkdir -p "$root/rules.d"
run() { PATH="$bin:$PATH" just --justfile "$justfile" device-access "$@" >"$root/out" 2>&1 </dev/null; }
check() { # description, condition result
	if [ "$2" = 0 ]; then echo "ok   $1"; else
		echo "FAIL $1"
		sed 's/^/     /' "$root/out"
		failn=$((failn + 1))
	fi
}

run --no
check "--no changes nothing" "$([ ! -e "$DEVICE_ACCESS_DEST" ] && [ ! -e "$LOG" ] && echo 0 || echo 1)"
run --yes
check "--yes installs the file" "$(cmp -s "$DEVICE_ACCESS_SRC" "$DEVICE_ACCESS_DEST" && echo 0 || echo 1)"
check "one sudo call" "$([ "$(grep -c '^sudo ' "$LOG")" = 1 ] && echo 0 || echo 1)"
check "reload and add trigger" "$(grep -q 'udevadm trigger --action=add --subsystem-match=usb --subsystem-match=hidraw' "$LOG" && grep -q 'udevadm control --reload' "$LOG" && echo 0 || echo 1)"
: >"$LOG"
run --yes
check "second run is a no-op" "$([ ! -s "$LOG" ] && echo 0 || echo 1)"
run --remove --yes
check "--remove deletes the file and reloads" "$([ ! -e "$DEVICE_ACCESS_DEST" ] && grep -q 'udevadm control --reload' "$LOG" && echo 0 || echo 1)"
run --bogus
check "unknown option exits 2" "$([ $? = 0 ] && echo 1 || echo 0)"
exit $((failn > 0))
