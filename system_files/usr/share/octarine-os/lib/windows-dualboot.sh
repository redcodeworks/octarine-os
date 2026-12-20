#!/usr/bin/env bash
# Helper of `ujust windows-dualboot`: finds the Windows boot manager on a second disk and keeps ONE managed block with a GRUB menu entry for it
# in /boot/grub2/custom.cfg (a menuentry that chain-loads \EFI\Microsoft\Boot\bootmgfw.efi from the Windows EFI system partition, plus an
# optional `set timeout=N`). Default is a report; --apply writes; --remove deletes the block. Every other line of custom.cfg stays as it is.
#
# Why custom.cfg: on this image GRUB comes from bootupd with a static grub.cfg (no /etc/default/grub, no grub2-mkconfig). That file builds the
# boot entries with blscfg and, near its end, sources $prefix/custom.cfg when it exists. This helper never runs grub2-mkconfig or
# grub2-install and never touches bootupd or the Linux EFI system partition.
#
# Privilege: the whole job (mounting the candidate partitions read-only to look for the boot manager, writing /boot) runs in ONE root call: this
# script re-runs itself as `sudo bash <this file> --as-root ...` (a security-key touch, never retried). Inside, /boot is remounted read-write only
# for the write, and a trap puts it back to read-only (and unmounts and removes the temporary mount points) on every exit path.
#
# Test hooks (all optional): OCTARINE_WD_BOOT (default /boot), OCTARINE_WD_EFI_MOUNT (/boot/efi), OCTARINE_WD_EFI_SYS (/sys/firmware/efi),
# OCTARINE_WD_SB_FILE (the SecureBoot efivar), OCTARINE_MENU_LIB. lsblk, findmnt, mount, umount, blkid, os-prober and sudo come from PATH.
set -uo pipefail

begin_marker="# BEGIN octarine windows-dualboot"
end_marker="# END octarine windows-dualboot"
esp_guid="c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
boot=${OCTARINE_WD_BOOT:-/boot}
efi_mount=${OCTARINE_WD_EFI_MOUNT:-/boot/efi}
efi_sys=${OCTARINE_WD_EFI_SYS:-/sys/firmware/efi}
sb_file=${OCTARINE_WD_SB_FILE:-/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c}
usage="Usage: ujust windows-dualboot [--apply|--yes] [--no] [--remove] [--timeout N|keep] [--esp DEVICE] [--force] [-h]"

menu_lib="${OCTARINE_MENU_LIB:-/usr/share/octarine-os/lib/menu.sh}"
# shellcheck source=/dev/null
if [ -r "$menu_lib" ]; then . "$menu_lib"; fi

self=$(readlink -f "${BASH_SOURCE[0]}")
action=plan # plan, apply or remove
dry=1       # 1 = report only
timeout_arg=3
esp_arg=""
force=0

print_help() {
	printf '%s\n' 'Set up Windows dual boot in GRUB: `ujust windows-dualboot [--apply] [--remove] [--timeout N|keep] [--esp DEVICE] [--force]`. Without options it only REPORTS: it looks for the Windows boot manager (\EFI\Microsoft\Boot\bootmgfw.efi) on every EFI system partition except the one mounted at /boot/efi (each is mounted read-only in a temporary directory and unmounted again), and prints exactly the menu entry it would write. --apply writes a managed block between "# BEGIN octarine windows-dualboot" and "# END octarine windows-dualboot" into /boot/grub2/custom.cfg (created when missing; every other line is kept; an existing block is replaced in place; a timestamped backup is kept next to the file) and reads the file back to check it. --remove deletes the block again. --timeout N sets the menu timeout in seconds (1 to 60, default 3); --timeout keep leaves the timeout alone. --esp DEVICE names the Windows EFI system partition when more than one candidate is found. --force goes on although custom.cfg already has a Windows entry of your own outside the block. --yes is the same as --apply, --no forces the report. Exactly one candidate must match, otherwise the candidates are listed. Needs a GRUB system booted through UEFI (not systemd-boot) and refuses otherwise; it never runs grub2-mkconfig or grub2-install and never touches bootupd or the Linux EFI system partition. /boot is read-only on this image: it is remounted read-write for the write only and put back afterwards. Sudo is used ONCE for the whole run, also for the report (mounting a partition needs root): a security-key touch, never retried. Running it twice changes nothing the second time. If the Windows disk is BitLocker-encrypted, the first start through GRUB may ask for the recovery key; the "Windows Boot Manager" entry of the UEFI boot menu stays as the fallback. Undo: `ujust windows-dualboot --remove`, or copy the backup back. Not verified here: a real boot of the entry (needs your machine).'
}

die_opt() {
	echo "$1" >&2
	echo "$usage" >&2
	exit 2
}

parse() {
	while [ "$#" -gt 0 ]; do
		case "$1" in
		--apply | --yes)
			action=apply
			dry=0
			;;
		--no) dry=1 ;;
		--remove)
			action=remove
			dry=0
			;;
		--force) force=1 ;;
		--timeout)
			shift
			if [ "$#" -eq 0 ]; then die_opt "--timeout needs a number of seconds (1 to 60) or keep"; fi
			timeout_arg=$1
			;;
		--timeout=*) timeout_arg=${1#--timeout=} ;;
		--esp)
			shift
			if [ "$#" -eq 0 ]; then die_opt "--esp needs a device such as /dev/sdXN"; fi
			esp_arg=$1
			;;
		--esp=*) esp_arg=${1#--esp=} ;;
		help | --help | -h)
			print_help
			exit 0
			;;
		*) die_opt "Unknown option: $1" ;;
		esac
		shift
	done
	case "$timeout_arg" in
	keep) ;;
	'' | *[!0-9]*) die_opt "--timeout takes a whole number from 1 to 60, or keep" ;;
	*) if [ "$timeout_arg" -lt 1 ] || [ "$timeout_arg" -gt 60 ]; then die_opt "--timeout takes a whole number from 1 to 60, or keep"; fi ;;
	esac
	case "$esp_arg" in '' | /dev/*) ;; *) die_opt "--esp needs a device path starting with /dev/" ;; esac
}

# ---- the managed block ------------------------------------------------------------------------------------------------------------------

# block_text UUID: the managed block as written to custom.cfg
block_text() {
	printf '%s\n' "$begin_marker"
	if [ "$timeout_arg" != keep ]; then printf 'set timeout=%s\n' "$timeout_arg"; fi
	cat <<EOF
menuentry "Windows Boot Manager" --class windows --class os {
	insmod part_gpt
	insmod fat
	insmod chain
	search --no-floppy --fs-uuid --set=root $1
	chainloader /EFI/Microsoft/Boot/bootmgfw.efi
}
EOF
	printf '%s\n' "$end_marker"
}

# markers_ok FILE: 0 when the file has no block or exactly one well-formed block
markers_ok() {
	local b e first
	b=$(grep -cxF -- "$begin_marker" "$1")
	e=$(grep -cxF -- "$end_marker" "$1")
	[ "$b" = 0 ] && [ "$e" = 0 ] && return 0
	[ "$b" = 1 ] && [ "$e" = 1 ] || return 1
	first=$(grep -xF -e "$begin_marker" -e "$end_marker" "$1" | head -n1)
	[ "$first" = "$begin_marker" ]
}
has_block() { grep -qxF -- "$begin_marker" "$1"; }
strip_block() { awk -v b="$begin_marker" -v e="$end_marker" '$0 == b { s = 1; next } $0 == e { s = 0; next } !s { print }' "$1"; }
replace_block() { awk -v b="$begin_marker" -v e="$end_marker" -v rf="$2" '$0 == b { while ((getline l < rf) > 0) print l; s = 1; next } $0 == e { s = 0; next } !s { print }' "$1"; }
extract_block() { awk -v b="$begin_marker" -v e="$end_marker" '$0 == b { s = 1 } s { print } $0 == e { s = 0 }' "$1"; }

# ---- clean up on every exit path --------------------------------------------------------------------------------------------------------

cur_mp=""
remounted=0
work=""
cleanup() {
	local rc=$?
	trap - EXIT INT TERM HUP
	if [ -n "$cur_mp" ]; then
		umount "$cur_mp" 2>/dev/null
		rmdir "$cur_mp" 2>/dev/null || echo "WARNING: could not remove the temporary mount point $cur_mp (check: findmnt $cur_mp)" >&2
	fi
	if [ -n "$work" ] && [ -d "$work" ]; then rm -rf -- "$work"; fi
	if [ "$remounted" = 1 ]; then
		if mount -o remount,ro "$boot" 2>/dev/null; then echo "$boot is read-only again."; else
			echo "WARNING: could not remount $boot read-only. Run: sudo mount -o remount,ro $boot" >&2
			[ "$rc" -ne 0 ] || rc=1
		fi
	fi
	exit "$rc"
}

# ---- looking at the machine -------------------------------------------------------------------------------------------------------------

kv() { # KEY LINE: the value of KEY="..." in an lsblk -P line
	local re="(^| )$1=\"([^\"]*)\""
	if [[ $2 =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

boot_is_mount() { findmnt -n -M "$boot" >/dev/null 2>&1; }
boot_is_ro() {
	local o
	o=$(findmnt -n -o OPTIONS -M "$boot" 2>/dev/null) || return 1
	case ",$o," in *,ro,*) return 0 ;; esac
	return 1
}

# secure_boot: prints enabled, disabled or unknown
secure_boot() {
	local v
	if [ -r "$sb_file" ]; then
		v=$(od -An -tu1 -j4 -N1 "$sb_file" 2>/dev/null | tr -d ' ')
		case "$v" in 1) echo enabled; return ;; 0) echo disabled; return ;; esac
	fi
	if command -v mokutil >/dev/null 2>&1; then
		v=$(mokutil --sb-state 2>/dev/null)
		case "$v" in *"SecureBoot enabled"*) echo enabled; return ;; *"SecureBoot disabled"*) echo disabled; return ;; esac
	fi
	echo unknown
}

# has_bootmgfw DEVICE: 0 yes, 1 no, 2 could not mount. Read-only, noexec, nosuid, nodev, in a temporary directory.
has_bootmgfw() {
	local r
	cur_mp=$(mktemp -d "${TMPDIR:-/tmp}/octarine-wd-esp.XXXXXX") || return 2
	if ! mount -t vfat -o ro,noexec,nosuid,nodev "$1" "$cur_mp" 2>/dev/null; then
		rmdir "$cur_mp" 2>/dev/null
		cur_mp=""
		return 2
	fi
	if [ -f "$cur_mp/EFI/Microsoft/Boot/bootmgfw.efi" ]; then r=0; else r=1; fi
	if umount "$cur_mp"; then
		rmdir "$cur_mp" 2>/dev/null
		cur_mp=""
	else
		echo "WARNING: could not unmount $cur_mp; leaving it for the cleanup." >&2
	fi
	return "$r"
}

# find_esp: sets win_dev, win_uuid, win_disk; returns 0 on exactly one match, 1 otherwise (after printing why)
find_esp() {
	local lines line path parttype fstype uuid pk linux_esp="" cands=() unreadable=() examined=() c
	lines=$(lsblk -P -o PATH,PKNAME,PARTTYPE,FSTYPE,UUID 2>/dev/null) || {
		echo "Could not list the block devices (lsblk failed)." >&2
		return 1
	}
	all_lines=$lines
	linux_esp=$(findmnt -n -o SOURCE -M "$efi_mount" 2>/dev/null | head -n1)
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		path=$(kv PATH "$line")
		parttype=$(kv PARTTYPE "$line")
		fstype=$(kv FSTYPE "$line")
		[ "${parttype,,}" = "$esp_guid" ] || continue
		[ "$fstype" = vfat ] || continue
		if [ -n "$linux_esp" ] && [ "$path" = "$linux_esp" ]; then continue; fi
		if [ -n "$esp_arg" ] && [ "$path" != "$esp_arg" ]; then continue; fi
		examined+=("$path")
		has_bootmgfw "$path"
		case $? in
		0) cands+=("$path") ;;
		2) unreadable+=("$path") ;;
		esac
	done <<<"$lines"
	if [ -n "$esp_arg" ] && [ "${#examined[@]}" -eq 0 ]; then
		echo "Refused: $esp_arg is not an EFI system partition with a FAT file system here, or it is the Linux one mounted at $efi_mount." >&2
		return 1
	fi
	if [ "${#cands[@]}" -eq 0 ]; then
		echo "No Windows boot manager found: none of the other EFI system partitions (${examined[*]:-none found}) has EFI/Microsoft/Boot/bootmgfw.efi." >&2
		if [ "${#unreadable[@]}" -gt 0 ]; then echo "Could not mount read-only: ${unreadable[*]}" >&2; fi
		echo "Nothing to do. Is Windows installed in UEFI mode, on a disk that is connected?" >&2
		return 1
	fi
	if [ "${#cands[@]}" -gt 1 ]; then
		echo "More than one partition carries a Windows boot manager:" >&2
		for c in "${cands[@]}"; do echo "  $c" >&2; done
		echo "Run again with --esp DEVICE to name the one to use (for example: ujust windows-dualboot --esp ${cands[0]})." >&2
		return 1
	fi
	win_dev=${cands[0]}
	while IFS= read -r line; do
		[ "$(kv PATH "$line")" = "$win_dev" ] || continue
		uuid=$(kv UUID "$line")
		pk=$(kv PKNAME "$line")
	done <<<"$lines"
	if [ -z "$uuid" ]; then uuid=$(blkid -s UUID -o value "$win_dev" 2>/dev/null); fi
	uuid=${uuid,,}
	if ! [[ $uuid =~ ^[0-9a-f]{4}-[0-9a-f]{4}$ ]]; then
		echo "Refused: the FAT UUID of $win_dev is '${uuid:-empty}', not the expected form XXXX-XXXX. Nothing was changed." >&2
		return 1
	fi
	win_uuid=$uuid
	win_disk=$pk
	return 0
}

# bitlocker_on_disk DISK: 0 when a partition of that disk is a BitLocker volume
bitlocker_on_disk() {
	local line
	[ -n "$1" ] || return 1
	while IFS= read -r line; do
		[ "$(kv PKNAME "$line")" = "$1" ] || continue
		case "$(kv FSTYPE "$line")" in *[Bb]it[Ll]ocker*) return 0 ;; esac
	done <<<"$all_lines"
	return 1
}

# osprober_opinion DEVICE: info only
osprober_opinion() {
	local out line dev
	command -v os-prober >/dev/null 2>&1 || {
		echo "os-prober: not installed (second opinion skipped)."
		return
	}
	if command -v timeout >/dev/null 2>&1; then out=$(timeout 90 os-prober 2>/dev/null); else out=$(os-prober 2>/dev/null); fi
	line=$(grep -i 'bootmgfw.efi' <<<"$out" | head -n1)
	if [ -z "$line" ]; then
		echo "os-prober: did not list a Windows boot manager (information only; the direct look above decides)."
		return
	fi
	dev=${line%%@*}
	if [ "$dev" = "$1" ]; then echo "os-prober: agrees ($dev)."; else echo "os-prober: lists $dev, not $1 (information only; the direct look above decides)."; fi
}

# ---- the root part ----------------------------------------------------------------------------------------------------------------------

root_main() {
	local cfgdir cfg eff_timeout sb st new blockf now backup tmp mode_old
	cfgdir="$boot/grub2"
	cfg="$cfgdir/custom.cfg"
	all_lines=""
	trap cleanup EXIT INT TERM HUP

	if [ ! -d "$efi_sys" ]; then
		echo "Refused: this system was not started through UEFI ($efi_sys is missing); the Windows entry chain-loads an EFI program." >&2
		exit 1
	fi
	if [ ! -f "$cfgdir/grub.cfg" ]; then
		echo "Refused: $cfgdir/grub.cfg does not exist, so GRUB is not the boot loader here (a systemd-boot or composefs system?). Nothing was changed." >&2
		exit 1
	fi
	if ! grep -q 'custom\.cfg' "$cfgdir/grub.cfg"; then
		echo "Refused: $cfgdir/grub.cfg never reads custom.cfg, so an entry there would not show up. Nothing was changed." >&2
		exit 1
	fi
	sb=$(secure_boot)
	case "$sb" in
	enabled) echo "Secure Boot: enabled." ;;
	disabled) echo "Secure Boot: disabled." ;;
	*) echo "WARNING: could not read the Secure Boot state (continuing; it does not change what is written)." >&2 ;;
	esac
	if [ -e "$cfg" ] && ! markers_ok "$cfg"; then
		echo "Refused: $cfg has unbalanced or repeated '$begin_marker' / '$end_marker' lines. Fix them by hand; nothing was changed." >&2
		exit 1
	fi
	work=$(mktemp -d "${TMPDIR:-/tmp}/octarine-wd.XXXXXX") || exit 1
	new="$work/custom.cfg.new"
	blockf="$work/block"

	if [ "$action" = remove ]; then
		if [ ! -e "$cfg" ] || ! has_block "$cfg"; then
			echo "Nothing to remove: $cfg has no octarine windows-dualboot block."
			exit 0
		fi
		strip_block "$cfg" >"$new"
		echo "Would remove the managed block from $cfg:"
		extract_block "$cfg" | sed 's/^/  | /'
	else
		if ! find_esp; then exit 1; fi
		echo "Windows boot manager: $win_dev (FAT UUID $win_uuid), file EFI/Microsoft/Boot/bootmgfw.efi."
		osprober_opinion "$win_dev"
		block_text "$win_uuid" >"$blockf"
		if [ -e "$cfg" ] && has_block "$cfg"; then
			replace_block "$cfg" "$blockf" >"$new"
		elif [ -s "$cfg" ]; then
			cat "$cfg" >"$new"
			if [ -n "$(tail -c1 "$cfg")" ]; then echo >>"$new"; fi
			cat "$blockf" >>"$new"
		else
			cat "$blockf" >"$new"
		fi
		if [ -e "$cfg" ] && strip_block "$cfg" | grep -qi 'bootmgfw\.efi'; then
			echo "$cfg already has a Windows entry of your own outside the managed block; a second entry would only duplicate it." >&2
			if [ "$force" != 1 ] && [ "$dry" != 1 ]; then
				echo "Refused: remove your entry first (a backup is made by this recipe, but do it by hand), or use --force to add ours as well. Nothing was changed." >&2
				exit 1
			fi
			[ "$dry" != 1 ] || echo "(--apply would refuse until you remove it or add --force.)" >&2
		fi
		if [ "$timeout_arg" = keep ]; then eff_timeout="left alone"; else eff_timeout="${timeout_arg} seconds"; fi
		echo "Menu timeout: $eff_timeout."
		if bitlocker_on_disk "$win_disk"; then
			echo "BitLocker: a partition of the Windows disk is BitLocker-encrypted. The first start through GRUB may ask for the BitLocker recovery key (the boot path differs from the one Windows measured). Have the key at hand."
		fi
		echo "Will write to $cfg:"
		sed 's/^/  | /' "$blockf"
	fi

	if [ -e "$cfg" ] && cmp -s "$cfg" "$new"; then
		echo "Already set up: $cfg already has exactly this. Nothing changed."
		exit 0
	fi
	if [ ! -e "$cfg" ] && [ "$action" = remove ]; then exit 0; fi
	if [ "$dry" = 1 ]; then
		echo "Plan only: nothing was written. To write it: ujust windows-dualboot --apply$([ "$timeout_arg" = 3 ] || echo " --timeout $timeout_arg")"
		echo "Fallback if GRUB does not show it: the UEFI boot menu keeps its own 'Windows Boot Manager' entry."
		exit 0
	fi

	# the write: /boot is a separate read-only mount on this image
	if boot_is_mount && boot_is_ro; then
		echo "Remounting $boot read-write for the write (put back to read-only afterwards)."
		if ! mount -o remount,rw "$boot"; then
			echo "Failed: could not remount $boot read-write. Nothing was changed." >&2
			exit 1
		fi
		remounted=1
	fi
	mkdir -p "$cfgdir" || exit 1
	backup=""
	if [ -e "$cfg" ]; then
		now=$(date +%Y%m%d-%H%M%S)
		backup="$cfg.octarine-backup-$now"
		if ! cp -p "$cfg" "$backup"; then
			echo "Failed: could not write the backup $backup. Nothing was changed." >&2
			exit 1
		fi
		mode_old=$(stat -c %a "$cfg" 2>/dev/null)
	fi
	if [ "$action" = remove ] && [ ! -s "$new" ]; then
		rm -f -- "$cfg" || {
			echo "Failed: could not remove $cfg (backup: $backup)." >&2
			exit 1
		}
		echo "Removed: the block was all of $cfg, so the file is gone. Backup: $backup"
		[ ! -e "$cfg" ] || exit 1
	else
		tmp="$cfgdir/.custom.cfg.octarine-tmp.$$"
		if ! cat "$new" >"$tmp" || ! chmod "${mode_old:-644}" "$tmp" || ! mv -f -- "$tmp" "$cfg"; then
			rm -f -- "$tmp"
			echo "Failed: could not write $cfg${backup:+ (the old file is untouched, backup $backup)}." >&2
			exit 1
		fi
		sync "$cfg" 2>/dev/null || sync
		# read it back
		if [ "$action" = remove ]; then
			if has_block "$cfg" || ! cmp -s "$cfg" "$new"; then
				echo "Failed: the block is still in $cfg after the write. Backup: $backup" >&2
				exit 1
			fi
			echo "Removed the managed block from $cfg. Backup: $backup"
		else
			if ! cmp -s <(extract_block "$cfg") "$blockf" || ! cmp -s <(strip_block "$cfg") <(if [ -n "$backup" ]; then strip_block "$backup"; fi); then
				echo "Failed: the file read back from $cfg does not match what was meant to be written. Backup: ${backup:-none (the file is new)}" >&2
				exit 1
			fi
			echo "Wrote the managed block to $cfg and read it back: the block matches and every other line is unchanged.${backup:+ Backup: $backup}"
		fi
	fi
	st=0
	if [ "$action" = apply ]; then
		echo "Next: reboot and look for the 'Windows Boot Manager' entry in the GRUB menu (shown for the timeout above)."
		echo "Fallback: the UEFI boot menu still has its own 'Windows Boot Manager' entry."
		echo "Undo: ujust windows-dualboot --remove${backup:+ (or: sudo cp $backup $cfg, with $boot remounted read-write)}"
	fi
	exit "$st"
}

main() {
	if [ "${1:-}" = --as-root ]; then
		shift
		parse "$@"
		root_main
		return
	fi
	parse "$@"
	if [ "$(id -u)" = 0 ]; then
		root_main
		return
	fi
	if ! command -v sudo >/dev/null 2>&1; then
		echo "Failed: sudo is not available; run this as root." >&2
		exit 1
	fi
	echo "Uses sudo once for the whole run (a security-key touch, never retried): mounting the Windows partition read-only needs root."
	sudo bash "$self" --as-root "$@"
}
main "$@"
