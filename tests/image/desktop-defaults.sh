#!/usr/bin/env bash
# The dconf defaults compile (dconf compile into a temp file, when the dconf tool exists; else a keyfile syntax check of the sections) and hold the 45-minute idle and
# lock settings, and the motd prints nothing for root (a stub `id`) while it still prints for another user. Needs: bash, python3; dconf for the compile.
# Run: tests/image/desktop-defaults.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failn=0
t() { if bash -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; failn=$((failn + 1)); fi; }
keyfile="$here/system_files/etc/dconf/db/distro.d/90-octarine-os"
if command -v dconf >/dev/null 2>&1; then
	mkdir -p "$root/d"
	cp "$keyfile" "$root/d/90-octarine-os"
	t "dconf compile accepts the keyfile" "dconf compile '$root/db' '$root/d'"
	t "the compiled database holds the idle and lock keys" "grep -aq idle-delay '$root/db' && grep -aq lock-delay '$root/db' && grep -aq lock-enabled '$root/db'"
else
	echo "note: dconf is not installed here: keyfile syntax check only"
fi
t "the keyfile has idle-delay 2700 and lock-delay 0 and lock-enabled true in the right sections" "python3 -I - '$keyfile' <<'PY'
import configparser, sys
c = configparser.RawConfigParser(strict=True)
c.optionxform = str
c.read(sys.argv[1])
assert c['org/gnome/desktop/session']['idle-delay'] == 'uint32 2700'
assert c['org/gnome/desktop/screensaver']['lock-delay'] == 'uint32 0'
assert c['org/gnome/desktop/screensaver']['lock-enabled'] == 'true'
PY"
motd="$here/system_files/usr/libexec/octarine-os/motd"
mkdir -p "$root/bin" "$root/home"
printf '#!/bin/sh\necho "FASTFETCH"\n' >"$root/bin/fastfetch"
chmod +x "$root/bin/fastfetch"
t "the motd prints for an ordinary user" "printf '#!/bin/sh\necho 1000\n' >'$root/bin/id'; chmod +x '$root/bin/id'; PATH='$root/bin':\$PATH HOME='$root/home' OCTARINE_MOTD_FORCE_TTY=1 bash '$motd' | grep -q FASTFETCH"
t "the motd prints nothing and exits 0 for root" "printf '#!/bin/sh\necho 0\n' >'$root/bin/id'; chmod +x '$root/bin/id'; out=\$(PATH='$root/bin':\$PATH HOME='$root/home' OCTARINE_MOTD_FORCE_TTY=1 bash '$motd'); rc=\$?; [ \$rc = 0 ] && [ -z \"\$out\" ]"
[ "$failn" = 0 ]
