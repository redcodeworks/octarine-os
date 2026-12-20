#!/usr/bin/env bash
# Test for `ujust windows-dualboot` (60-custom.just, helper lib/windows-dualboot.sh): detection, report, managed block, idempotence, removal,
# refusals, remount handling. Everything is fake: a temp /boot and EFI mount, and sudo, lsblk, findmnt, mount, umount, blkid and os-prober on
# PATH (no root, no real /boot). All identifiers are made-up. Needs: bash, just, awk, cmp.
# Run: tests/recipes/windows-dualboot.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
justfile="$here/system_files/usr/share/ublue-os/just/60-custom.just"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failn=0
bin="$root/bin"
boot="$root/boot"
mkdir -p "$bin" "$boot/grub2" "$root/esp/sdb1/EFI/Microsoft/Boot" "$root/esp/sda1/EFI/fedora" "$root/sys-efi"
: >"$root/esp/sdb1/EFI/Microsoft/Boot/bootmgfw.efi"
printf 'set timeout_style=menu\nset timeout=1\nsource $prefix/custom.cfg\n' >"$boot/grub2/grub.cfg"
echo ro,relatime >"$root/bootopts"
export LOG="$root/log" ROOT="$root"
export OCTARINE_WD_BOOT="$boot" OCTARINE_WD_EFI_MOUNT="$root/efi" OCTARINE_WD_EFI_SYS="$root/sys-efi" OCTARINE_WD_SB_FILE="$root/sb"
export OCTARINE_WINDOWS_DUALBOOT_LIB="$here/system_files/usr/share/octarine-os/lib/windows-dualboot.sh"
export OCTARINE_MENU_LIB="$here/system_files/usr/share/octarine-os/lib/menu.sh" TMPDIR="$root/tmp"
mkdir -p "$TMPDIR"
printf '\x06\x00\x00\x00\x01' >"$root/sb"

printf '#!/bin/bash\necho "sudo $*" >>"$LOG"; exec "$@"\n' >"$bin/sudo"
cat >"$bin/lsblk" <<'STUB'
#!/bin/bash
cat "$ROOT/lsblk.out"
STUB
cat >"$bin/findmnt" <<'STUB'
#!/bin/bash
case "$*" in
*"-o SOURCE"*) echo /dev/sda1 ;;
*"-o OPTIONS"*) cat "$ROOT/bootopts" ;;
*) [ -f "$ROOT/notmount" ] && exit 1; echo "$OCTARINE_WD_BOOT" ;;
esac
STUB
cat >"$bin/mount" <<'STUB'
#!/bin/bash
echo "mount $*" >>"$LOG"
case "$*" in
*remount,rw*) echo rw,relatime >"$ROOT/bootopts"; [ -f "$ROOT/failrw" ] && exit 1; exit 0 ;;
*remount,ro*) echo ro,relatime >"$ROOT/bootopts"; exit 0 ;;
esac
dev=${@: -2:1}; mp=${@: -1}
src="$ROOT/esp/$(basename "$dev")"
[ -d "$src" ] || exit 32
cp -r "$src/." "$mp/"
STUB
cat >"$bin/umount" <<'STUB'
#!/bin/bash
echo "umount $*" >>"$LOG"
find "$1" -mindepth 1 -delete
STUB
printf '#!/bin/bash\necho 2222-3333\n' >"$bin/blkid"
printf '#!/bin/bash\n[ -f "$ROOT/osp" ] && cat "$ROOT/osp"; exit 0\n' >"$bin/os-prober"
chmod +x "$bin"/*
for c in bash just sed grep cut mktemp cmp tr sort head tail basename cat rm rmdir mkdir cp mv id dirname ls env tput printf awk od stat chmod date find readlink sync timeout dirname; do
	p=$(command -v "$c") && ln -sf "$p" "$bin/$c"
done

lsblk_two() {
	cat >"$root/lsblk.out" <<'EOT'
PATH="/dev/sda" PKNAME="" PARTTYPE="" FSTYPE="" UUID=""
PATH="/dev/sda1" PKNAME="sda" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" FSTYPE="vfat" UUID="1111-AAAA"
PATH="/dev/sdb1" PKNAME="sdb" PARTTYPE="C12A7328-F81F-11D2-BA4B-00A0C93EC93B" FSTYPE="vfat" UUID="1111-BBBB"
PATH="/dev/sdb2" PKNAME="sdb" PARTTYPE="ebd0a0a2-b9e5-4433-87c0-68b6b72699c7" FSTYPE="BitLocker" UUID="x"
EOT
}
lsblk_two
run() { PATH="$bin" just --justfile "$justfile" windows-dualboot "$@" >"$root/out" 2>&1 </dev/null; }
t() {
	if [ "$2" = 0 ]; then echo "ok   $1"; else
		echo "FAIL $1"
		sed 's/^/     /' "$root/out"
		failn=$((failn + 1))
	fi
}
cfg="$boot/grub2/custom.cfg"
nsudo() { grep -c '^sudo ' "$LOG" 2>/dev/null; }
b() { grep -c '^# BEGIN octarine windows-dualboot$' "$cfg" 2>/dev/null; }
ok() { [ "$1" = 0 ] && echo 0 || echo 1; }

: >"$LOG"
run
rc=$?
t "report: exit 0, one sudo, finds the entry, writes nothing" "$([ $rc = 0 ] && [ "$(nsudo)" = 1 ] && grep -q 'search --no-floppy --fs-uuid --set=root 1111-bbbb' "$root/out" && ! grep -q 'remount' "$LOG" && [ ! -e "$cfg" ] && echo 0 || echo 1)"
t "report: BitLocker reminder, Linux ESP never mounted" "$(grep -q 'BitLocker' "$root/out" && ! grep -q 'mount .*sda1' "$LOG" && echo 0 || echo 1)"
t "report: mounts are read-only, noexec, nosuid, nodev; all unmounted" "$(grep -q 'ro,noexec,nosuid,nodev' "$LOG" && [ "$(grep -c '^mount -t' "$LOG")" = "$(grep -c '^umount' "$LOG")" ] && [ -z "$(ls "$TMPDIR")" ] && echo 0 || echo 1)"

: >"$LOG"
run --apply
rc=$?
t "apply: creates custom.cfg with the block and timeout 3" "$([ $rc = 0 ] && [ "$(b)" = 1 ] && grep -qx 'set timeout=3' "$cfg" && grep -q 'chainloader /EFI/Microsoft/Boot/bootmgfw.efi' "$cfg" && echo 0 || echo 1)"
t "apply: remounted rw then ro, /boot ends read-only, one sudo" "$([ "$(grep -c 'remount,rw' "$LOG")" = 1 ] && grep -q 'remount,ro' "$LOG" && grep -q '^ro' "$root/bootopts" && [ "$(nsudo)" = 1 ] && echo 0 || echo 1)"
: >"$LOG"
run --apply
t "apply again: already set up, no remount, no backup" "$(grep -q 'Already set up' "$root/out" && ! grep -q remount "$LOG" && ! ls "$boot/grub2" | grep -q backup && echo 0 || echo 1)"

printf '# my line\nset default=0\n' >"$cfg.new" && cat "$cfg" >>"$cfg.new" && printf '# tail line\n' >>"$cfg.new" && mv "$cfg.new" "$cfg"
run --apply --timeout 10
t "apply with a changed timeout: block replaced in place, other lines kept, backup made" "$(grep -qx 'set timeout=10' "$cfg" && [ "$(b)" = 1 ] && head -n2 "$cfg" | grep -qx 'set default=0' && tail -n1 "$cfg" | grep -qx '# tail line' && ls "$boot/grub2" | grep -q 'custom.cfg.octarine-backup-' && echo 0 || echo 1)"
run --apply --timeout keep
t "timeout keep: no timeout line in the block" "$(! grep -q 'set timeout=' "$cfg" && [ "$(b)" = 1 ] && echo 0 || echo 1)"
run --timeout 0
t "timeout 0 is refused with exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"
run --timeout abc
t "timeout abc is refused with exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"
run --timeout 61
t "timeout 61 is refused with exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"

run --remove
t "remove: block gone, user lines kept" "$([ "$(b)" = 0 ] && grep -qx '# my line' "$cfg" && grep -qx '# tail line' "$cfg" && echo 0 || echo 1)"
run --remove
t "remove again: nothing to remove" "$(grep -q 'Nothing to remove' "$root/out" && echo 0 || echo 1)"

# a hand-written Windows entry outside the block is not duplicated
printf 'menuentry "Win" {\n chainloader /EFI/Microsoft/Boot/bootmgfw.efi\n}\n' >>"$cfg"
before=$(cat "$cfg")
run --apply
t "own Windows entry: refused, file unchanged" "$([ $? = 1 ] && [ "$(cat "$cfg")" = "$before" ] && echo 0 || echo 1)"
run --apply --force
t "own Windows entry with --force: block added" "$([ "$(b)" = 1 ] && echo 0 || echo 1)"
rm -f "$cfg"

# the file written by a failed remount is left alone, nothing else changes
touch "$root/failrw"
run --apply
t "remount failure: exit 1, no file" "$([ $? = 1 ] && [ ! -e "$cfg" ] && echo 0 || echo 1)"
rm -f "$root/failrw"

# /boot not a mount point: no remount
touch "$root/notmount"
: >"$LOG"
run --apply
t "/boot not a mount: written without remount" "$([ "$(b)" = 1 ] && ! grep -q remount "$LOG" && echo 0 || echo 1)"
rm -f "$root/notmount" "$cfg"

# two candidates
mkdir -p "$root/esp/sdc1/EFI/Microsoft/Boot"
: >"$root/esp/sdc1/EFI/Microsoft/Boot/bootmgfw.efi"
echo 'PATH="/dev/sdc1" PKNAME="sdc" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" FSTYPE="vfat" UUID="1111-CCCC"' >>"$root/lsblk.out"
run --apply
t "two candidates: listed, --esp required, nothing written" "$([ $? = 1 ] && grep -q '/dev/sdb1' "$root/out" && grep -q -- '--esp' "$root/out" && [ ! -e "$cfg" ] && echo 0 || echo 1)"
run --apply --esp /dev/sdc1
t "--esp picks one" "$(grep -q 'root 1111-cccc' "$cfg" && echo 0 || echo 1)"
run --esp /dev/sda1
t "--esp of the Linux ESP is refused" "$([ $? = 1 ] && grep -q Refused "$root/out" && echo 0 || echo 1)"
rm -f "$cfg"
lsblk_two

# no Windows
rm -rf "$root/esp/sdb1/EFI/Microsoft" "$root/esp/sdc1"
run --apply
t "no Windows boot manager: exit 1, nothing written" "$([ $? = 1 ] && [ ! -e "$cfg" ] && echo 0 || echo 1)"

# refusals
mkdir -p "$root/esp/sdb1/EFI/Microsoft/Boot"
: >"$root/esp/sdb1/EFI/Microsoft/Boot/bootmgfw.efi"
mv "$boot/grub2/grub.cfg" "$root/grub.cfg.save"
run --apply
t "no grub.cfg: refused" "$([ $? = 1 ] && grep -q 'GRUB is not the boot loader' "$root/out" && echo 0 || echo 1)"
mv "$root/grub.cfg.save" "$boot/grub2/grub.cfg"
rm -rf "$root/sys-efi"
run --apply
t "not booted through UEFI: refused" "$([ $? = 1 ] && echo 0 || echo 1)"
mkdir -p "$root/sys-efi"
rm -f "$root/sb"
run
t "unreadable Secure Boot state only warns" "$([ $? = 0 ] && grep -q 'WARNING.*Secure Boot' "$root/out" && echo 0 || echo 1)"
printf 'x\n# BEGIN octarine windows-dualboot\n' >"$cfg"
run --apply
t "unbalanced markers: refused, file untouched" "$([ $? = 1 ] && [ "$(cat "$cfg")" = "$(printf 'x\n# BEGIN octarine windows-dualboot')" ] && echo 0 || echo 1)"
rm -f "$cfg"
run --bogus
t "unknown option: exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"
run --help
t "help: exit 0" "$([ $? = 0 ] && grep -q -- '--apply' "$root/out" && echo 0 || echo 1)"

echo
if [ "$failn" = 0 ]; then echo "all passed"; else echo "$failn failed"; exit 1; fi
