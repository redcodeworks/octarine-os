#!/usr/bin/env bash
# The F13..F24 XKB override ships: the symbols file defines all twelve keys as plain function keys, the rules file adds the option on top of the
# stock evdev rules, and the dconf default turns the option on. Needs: bash, python3.
# Run: tests/image/xkb-f13-f24.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
sf="$here/system_files"
failn=0
t() { if bash -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; failn=$((failn + 1)); fi; }
t "symbols file defines FK13..FK24 as one-level F13..F24" "for n in \$(seq 13 24); do grep -q \"key <FK\$n> { type\\[Group1\\] = \\\"ONE_LEVEL\\\", \\[ F\$n \\] };\" '$sf/etc/xkb/symbols/custom' || exit 1; done; grep -q 'xkb_symbols \"f13_f24\"' '$sf/etc/xkb/symbols/custom'"
t "symbols file explains why and how to undo" "grep -q '^// Why:' '$sf/etc/xkb/symbols/custom' && grep -q '^// Undo' '$sf/etc/xkb/symbols/custom'"
t "rules file includes the stock evdev rules and maps the option" "grep -qx '! include %S/evdev' '$sf/etc/xkb/rules/evdev' && grep -qx '  custom:f13_f24 = +custom(f13_f24)' '$sf/etc/xkb/rules/evdev'"
t "dconf default sets xkb-options to custom:f13_f24" "python3 -I - '$sf/etc/dconf/db/distro.d/90-octarine-os' <<'PY'
import configparser, sys
c = configparser.RawConfigParser(strict=True)
c.optionxform = str
c.read(sys.argv[1])
assert c['org/gnome/desktop/input-sources']['xkb-options'] == \"['custom:f13_f24']\"
PY"
[ "$failn" = 0 ]
