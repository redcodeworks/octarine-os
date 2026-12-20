#!/usr/bin/env bash
# systemd-remount-fs.service fails on every boot (root is a read-only composefs overlay: "No changes allowed in reconfigure"), so the image masks it: the unit file in
# /etc is a symlink to /dev/null, the standard mask. Checks the file in the repo, that git stores it as a symlink (mode 120000) and that the build's copy (cp -a, as
# build.sh does) keeps it a symlink to /dev/null. Also asserts the same for the user units grub-boot-success.service/.timer (read-only /boot). Needs: bash, git. Run: tests/image/remount-mask.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failn=0
t() { if bash -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; failn=$((failn + 1)); fi; }
rel=system_files/etc/systemd/system/systemd-remount-fs.service
t "the mask is a symlink to /dev/null in the repository" "[ -L '$here/$rel' ] && [ \"\$(readlink '$here/$rel')\" = /dev/null ]"
t "git tracks it as a symlink (mode 120000)" "git -C '$here' ls-files -s -- '$rel' | grep -q '^120000 '"
mkdir -p "$root/out"
cp -af "$here/system_files/etc/." "$root/out/"
t "the build's cp -a keeps it a symlink to /dev/null" "[ -L '$root/out/systemd/system/systemd-remount-fs.service' ] && [ \"\$(readlink '$root/out/systemd/system/systemd-remount-fs.service')\" = /dev/null ]"
for u in grub-boot-success.service grub-boot-success.timer; do
  urel=system_files/etc/systemd/user/$u
  t "user unit $u: symlink to /dev/null in the repository, tracked as mode 120000" "[ -L '$here/$urel' ] && [ \"\$(readlink '$here/$urel')\" = /dev/null ] && git -C '$here' ls-files -s -- '$urel' | grep -q '^120000 '"
  t "the build's cp -a keeps $u a symlink to /dev/null" "[ -L '$root/out/systemd/user/$u' ] && [ \"\$(readlink '$root/out/systemd/user/$u')\" = /dev/null ]"
done
[ "$failn" = 0 ]
