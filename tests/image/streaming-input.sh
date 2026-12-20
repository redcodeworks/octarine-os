#!/usr/bin/env bash
# The image's own input files for streaming hosts (the Sunshine Flatpak, Steam Remote Play): the uhid module is loaded, and the udev rules grant uinput and uhid and cover the
# virtual gamepads, every rule line carrying the uaccess tag. Needs: bash, grep. Run: tests/image/streaming-input.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
rules="$here/system_files/usr/lib/udev/rules.d/60-octarine-streaming-input.rules"
conf="$here/system_files/usr/lib/modules-load.d/60-octarine-streaming-input.conf"
failn=0
t() { if bash -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; failn=$((failn + 1)); fi; }
t "modules-load loads uhid" "grep -qx uhid '$conf'"
t "the rules name uinput and uhid" "grep -q '^KERNEL==\"uinput\"' '$rules' && grep -q '^KERNEL==\"uhid\"' '$rules'"
t "every rule line is a KERNEL/SUBSYSTEM rule; the access rules carry TAG+=\"uaccess\"" "! grep -v '^#' '$rules' | grep -v '^\$' | grep -vE '^(KERNEL|SUBSYSTEM|SUBSYSTEMS)==' && [ \"\$(grep -c 'TAG+=\"uaccess\"' '$rules')\" = 6 ]"
t "the files credit the Sunshine rules they are adapted from" "grep -q 'GPL-3.0' '$rules' && grep -q 'GPL-3.0' '$conf'"
[ "$failn" = 0 ]
