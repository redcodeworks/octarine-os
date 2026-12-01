#!/usr/bin/env bash
# Test for `ujust device-access` (60-custom.just, helper lib/device-access.sh): rules generation per vendor, pre-ticks from a fake /sys tree, the
# fallback checklist, idempotence and removal, against a temp destination. sudo and udevadm are fakes (sudo runs the command as the current user). Needs: bash, just.
# Run: tests/recipes/device-access.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
justfile="$here/system_files/usr/share/ublue-os/just/60-custom.just"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failn=0
bin="$root/bin"
mkdir -p "$bin" "$root/rules.d"
printf '#!/bin/bash\necho "sudo $*" >>"$LOG"; exec "$@"\n' >"$bin/sudo"
printf '#!/bin/bash\necho "udevadm $*" >>"$LOG"\n' >"$bin/udevadm"
chmod +x "$bin/sudo" "$bin/udevadm"
export LOG="$root/log" OCTARINE_MENU_LIB="$here/system_files/usr/share/octarine-os/lib/menu.sh"
export DEVICE_ACCESS_DATA="$here/system_files/usr/share/octarine-os/udev" DEVICE_ACCESS_DEST_DIR="$root/rules.d" DEVICE_ACCESS_SYS="$root/sys"
export OCTARINE_DEVICE_ACCESS_LIB="$here/system_files/usr/share/octarine-os/lib/device-access.sh"
unset OCTARINE_MENU_FORCE_TTY
# a PATH without gum and ugum, so the fallback prompts are used even on a machine that has them
for c in bash just sed grep cut mktemp cmp tr sort head basename cat rm install id dirname ls env tput printf; do
	p=$(command -v "$c") && ln -sf "$p" "$bin/$c"
done
nogum="$bin"
run() { PATH="${RUNPATH:-$bin:$PATH}" just --justfile "$justfile" device-access "$@" >"$root/out" 2>&1 <"${STDIN:-/dev/null}"; }
t() { # description, condition status
	if [ "$2" = 0 ]; then echo "ok   $1"; else
		echo "FAIL $1"
		sed 's/^/     /' "$root/out"
		failn=$((failn + 1))
	fi
}
f() { echo "$root/rules.d/70-octarine-$1.rules"; }
has() { grep -qF -- "$2" "$(f "$1")"; }
nsudo() { grep -c '^sudo ' "$LOG" 2>/dev/null; }

run --vendor elgato --no
t "--no writes nothing" "$([ ! -e "$(f elgato)" ] && [ ! -e "$LOG" ] && echo 0 || echo 1)"
run --vendor elgato --yes
t "elgato: all devices, one sudo call" "$(has elgato '# 0fd9:0084 Stream Deck Plus' && has elgato '# 0fd9:009a Stream Deck Neo' && [ "$(nsudo)" = 1 ] && echo 0 || echo 1)"
t "elgato: usb and hidraw rule shapes" "$(has elgato 'SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="0fd9", ATTR{idProduct}=="0084", TAG+="uaccess"' && has elgato 'SUBSYSTEM=="hidraw", ATTRS{idVendor}=="0fd9", ATTRS{idProduct}=="0084", TAG+="uaccess"' && echo 0 || echo 1)"
t "trigger is add for usb and hidraw" "$(grep -q 'udevadm trigger --action=add --subsystem-match=usb --subsystem-match=hidraw$' "$LOG" && grep -q 'udevadm control --reload' "$LOG" && echo 0 || echo 1)"
: >"$LOG"
run --vendor elgato --yes
t "second run is a no-op" "$([ ! -s "$LOG" ] && echo 0 || echo 1)"
run --vendor logitech --yes
t "logitech: usb only" "$(has logitech 'ATTR{idProduct}=="c098"' && ! has logitech 'SUBSYSTEM=="hidraw"' && echo 0 || echo 1)"
run --vendor flipper --yes
t "flipper: manufacturer-keyed rules, no GROUP, tty trigger" "$(has flipper 'SUBSYSTEMS=="usb", ATTRS{idVendor}=="303a", ATTRS{idProduct}=="40??", ATTRS{manufacturer}=="Flipper Devices Inc.", TAG+="uaccess"' && ! grep -q GROUP "$(f flipper)" && grep -q 'subsystem-match=tty' "$LOG" && echo 0 || echo 1)"
run --vendor vkb --yes
t "vkb: vendor-wide rule has no product match" "$(has vkb 'SUBSYSTEM=="hidraw", ATTRS{idVendor}=="231d", TAG+="uaccess"' && has vkb 'ATTRS{idProduct}=="0200"' && ! has vkb 'SUBSYSTEM=="usb"' && echo 0 || echo 1)"
run --vendor thrustmaster --yes
t "thrustmaster generated" "$(has thrustmaster '# 044f:b66e T300RS wheel' && echo 0 || echo 1)"

# the checklist (fallback prompts on a fake terminal): vendor 1 (elgato is not first; list is sorted), pre-ticks from a fake /sys tree
mkdir -p "$root/sys/1-1" "$root/sys/1-2"
echo 0fd9 >"$root/sys/1-1/idVendor"
echo 009a >"$root/sys/1-1/idProduct"
echo 231d >"$root/sys/1-2/idVendor"
echo 0999 >"$root/sys/1-2/idProduct"
rm -f "$root"/rules.d/*
export OCTARINE_MENU_FORCE_TTY=1
n=$(PATH="$bin:$PATH" bash -c 'D=$DEVICE_ACCESS_DATA; i=0; for f in "$D"/*.devices; do i=$((i+1)); [ "$(basename "$f")" = elgato.devices ] && echo $i; done')
ne=$(grep -cvE '^(#|$)' "$DEVICE_ACCESS_DATA/elgato.devices")
# all Enter: only the plugged-in Neo is ticked; then Enter at the vendor menu leaves
{
	printf '%s\n' "$n"
	for _ in $(seq "$ne"); do echo; done
	echo
} >"$root/in"
RUNPATH="$nogum" STDIN="$root/in" run
t "checklist: only the plugged-in Neo is pre-ticked" "$(has elgato '# 0fd9:009a Stream Deck Neo' && ! has elgato '0084' && echo 0 || echo 1)"
# vendor-wide entry ticks for any plugged device of the vendor
nv=$(PATH="$bin:$PATH" bash -c 'D=$DEVICE_ACCESS_DATA; i=0; for f in "$D"/*.devices; do i=$((i+1)); [ "$(basename "$f")" = vkb.devices ] && echo $i; done')
{
	printf '%s\n' "$nv"
	for _ in 1 2 3 4 5; do echo; done
	echo
} >"$root/in"
RUNPATH="$nogum" STDIN="$root/in" run
t "checklist: vendor-wide entry pre-ticked by a plugged VKB device" "$(has vkb '# 231d:* Any VKB device' && ! has vkb '# 231d:0200' && echo 0 || echo 1)"
# unticking everything removes the file (answer n to the one installed row, then yes to the removal)
{
	printf '%s\n' "$n"
	for _ in $(seq "$ne"); do echo n; done
	echo y
	echo
} >"$root/in"
RUNPATH="$nogum" STDIN="$root/in" run
t "unticking everything removes the file" "$([ ! -e "$(f elgato)" ] && echo 0 || echo 1)"
unset OCTARINE_MENU_FORCE_TTY

run --vendor elgato --yes
run --vendor vkb --yes
run --remove --yes
t "--remove deletes every generated file" "$([ -z "$(ls "$root/rules.d")" ] && echo 0 || echo 1)"
run --remove --yes
t "second --remove is a no-op" "$(grep -q 'Already done' "$root/out" && echo 0 || echo 1)"
run --vendor elgato --yes
run --vendor vkb --yes
run --vendor vkb --remove --yes
t "--vendor --remove removes only that vendor" "$([ -e "$(f elgato)" ] && [ ! -e "$(f vkb)" ] && echo 0 || echo 1)"
run --vendor nope --yes
t "unknown vendor exits 2" "$([ $? = 0 ] && echo 1 || echo 0)"
run
t "bare run without a terminal lists vendors, exits 0" "$(grep -q 'Vendors:' "$root/out" && echo 0 || echo 1)"

# generated files pass udev's own checker, when this udevadm has `verify`
if [ -x /usr/bin/udevadm ] && /usr/bin/udevadm verify --help >/dev/null 2>&1; then
	run --vendor flipper --yes
	run --vendor thrustmaster --yes
	run --vendor logitech --yes
	run --vendor focusrite --yes
	rc=0
	for r in "$root"/rules.d/*.rules; do /usr/bin/udevadm verify --no-style "$r" >"$root/out" 2>&1 || rc=1; done
	t "udevadm verify accepts the generated files" "$rc"
else
	echo "skip udevadm verify (not available)"
fi
exit $((failn > 0))
