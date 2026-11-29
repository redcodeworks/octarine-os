#!/usr/bin/env bash
# Parses the udev rules file for the owner's USB devices and checks that each vendor:product pair has a uaccess rule for both the usb device node and
# the hidraw node. Run: tests/image/udev-devices.sh. Needs: bash, grep.
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
rules="$here/system_files/usr/lib/udev/rules.d/70-octarine-devices.rules"
failn=0
for id in 0fd9:0084 046d:c547 046d:c098 1235:8218; do
	for sub in usb hidraw; do
		if grep -E "^SUBSYSTEM==\"$sub\".*idVendor[}]==\"${id%:*}\".*idProduct[}]==\"${id#*:}\".*TAG\+=\"uaccess\"" "$rules" >/dev/null; then
			echo "ok   $id $sub"
		else
			echo "FAIL $id $sub: no uaccess rule"
			failn=$((failn + 1))
		fi
	done
done
exit $((failn > 0))
