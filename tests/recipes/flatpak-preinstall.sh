#!/usr/bin/env bash
# Thin test: `ujust flatpak-preinstall` installs from Flathub only. A stub flatpak reports the system remotes; the recipe must print the sudo
# fix (and exit 1) while a Fedora remote is enabled or Flathub is missing, and run `flatpak preinstall` only when the remotes are right.
# Needs: bash, just. Run: tests/recipes/flatpak-preinstall.sh
set -uo pipefail

here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
file="$here/system_files/usr/share/ublue-os/just/60-custom.just"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
pass=0
failn=0
ok() {
	pass=$((pass + 1))
	echo "ok   $1"
}
bad() {
	failn=$((failn + 1))
	echo "FAIL $1"
}
bin="$root/bin"
mkdir -p "$bin" "$root/lists"
printf '[Flatpak Preinstall org.example.App]\nBranch=stable\n' >"$root/lists/a.preinstall"
# stub flatpak: `remotes` prints $REMOTES (tab separated), `preinstall` logs the call
cat >"$bin/flatpak" <<'STUB'
#!/bin/bash
case "$1" in
remotes) printf '%b' "$REMOTES" ;;
preinstall) echo "preinstall $*" >>"$LOG" ;;
esac
exit 0
STUB
printf '#!/bin/bash\necho "$2 1.2.3.4"\n' >"$bin/getent"
chmod +x "$bin/flatpak" "$bin/getent"
export LOG="$root/log" FLATPAK_BIN="$bin/flatpak" FLATPAK_PREINSTALL_DIR="$root/lists" OCTARINE_MENU_LIB="$root/none" DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent

# run NAME REMOTES EXPECTED-EXIT PATTERN INSTALL(0|1) [recipe args...]
run() {
	local name=$1 remotes=$2 want=$3 pat=$4 inst=$5 got called=0
	shift 5
	: >"$LOG"
	REMOTES=$remotes PATH="$bin:$PATH" timeout 60 just --justfile "$file" flatpak-preinstall "$@" >"$root/out" 2>&1 </dev/null
	got=$?
	grep -q '^preinstall' "$LOG" && called=1
	if [ "$got" = "$want" ] && grep -qE -- "$pat" "$root/out" && [ "$called" = "$inst" ]; then ok "$name"; else
		bad "$name (exit $got, want $want; preinstall called: $called, want $inst)"
		sed 's/^/     /' "$root/out"
	fi
}

run "flathub only: no change, installs" 'flathub\tsystem\n' 0 'nothing to change' 1
run "fedora enabled: prints the disable command, no install" 'flathub\tsystem\nfedora\tsystem\n' 1 'sudo flatpak remote-modify --system --disable fedora$' 0
run "fedora-testing enabled is caught too" 'flathub\tsystem\nfedora\tsystem,disabled\nfedora-testing\tsystem\n' 1 'disable fedora-testing$' 0
run "fedora disabled already: no change" 'flathub\tsystem\nfedora\tsystem,disabled\nfedora-testing\tsystem,disabled\n' 0 'nothing to change' 1
run "flathub missing: prints the add command, no install" 'fedora\tsystem,disabled\n' 1 'sudo flatpak remote-add --system --if-not-exists flathub' 0
run "flathub disabled: prints the enable command" 'flathub\tsystem,disabled\n' 1 'sudo flatpak remote-modify --system --enable flathub$' 0
run "undo line is printed" 'flathub\tsystem\nfedora\tsystem\n' 1 'undo: sudo flatpak remote-modify --system --enable fedora' 0
run "dry run with a fedora remote: reports, exits 0, installs nothing" 'flathub\tsystem\nfedora\tsystem\n' 0 'remote changes above are needed' 0 --dry-run

echo
echo "passed: $pass, failed: $failn"
[ "$failn" = 0 ]
