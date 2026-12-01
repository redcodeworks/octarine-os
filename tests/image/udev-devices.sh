#!/usr/bin/env bash
# Checks that every line of the udev device data files (system_files/usr/share/octarine-os/udev/*.devices) is well formed: VID:PID with four hex digits
# (a PID may also be * or contain ? wildcards), a name, known nodes, and a title and subsystems line per file. Run: tests/image/udev-devices.sh. Needs: bash, grep.
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
failn=0
for f in "$here"/system_files/usr/share/octarine-os/udev/*.devices; do
	for key in title subsystems; do
		grep -q "^# $key: ." "$f" || {
			echo "FAIL $(basename "$f"): no '# $key:' line"
			failn=$((failn + 1))
		}
	done
	while IFS= read -r line; do
		case "$line" in '' | '#'*) continue ;; esac
		IFS='|' read -r id name nodes _ <<<"$line"
		id=${id//[[:space:]]/}
		nodes=${nodes//[[:space:]]/}
		if [[ "$id" =~ ^[0-9a-f]{4}:([0-9a-f?]{4}|\*)$ ]] && [ -n "${name//[[:space:]]/}" ] && [[ "$nodes" =~ ^(usb|hidraw|tty)(\+(usb|hidraw|tty))*$ ]]; then
			:
		else
			echo "FAIL $(basename "$f"): bad line: $line"
			failn=$((failn + 1))
		fi
	done <"$f"
	echo "ok   $(basename "$f")"
done
exit $((failn > 0))
