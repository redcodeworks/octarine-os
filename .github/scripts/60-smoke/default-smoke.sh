#!/usr/bin/env bash
# Smoke test of the default octarine-os image, run INSIDE the freshly built image (build.yml mounts this
# file and runs it with bash).
#
# Environment: REF (registry path of the image, for the signature policy), BASE_TAG (the base tag the build resolved).
# Two tiers (Kevin, 2026-12-20, after the daily build of 2026-12-15 failed on an exact os-release ID and a GNOME extension the changed
# base no longer shipped; both are cosmetics):
#   `check "<description>" "<command>"`  FATAL: a failure fails the build. ONLY what stops boot, update, login or signature verification: a kernel
#                                         and initramfs, IMAGE_ID, the signature policy, the sudo/polkit PAM fallbacks and the pam_u2f module,
#                                         sudoers, the firewalld config, the update timer, and the packages gdm, gnome-shell, mutter, systemd.
#   `warn  "<description>" "<command>"`  NON-FATAL: prints WARN and a GitHub `::warning::` annotation (and a line in $GITHUB_STEP_SUMMARY when
#                                         that variable is set; build.yml does not pass it into the container but copies the WARN and FAIL
#                                         lines of the output into the job summary itself), never sets `fail`. For everything else.
#                                         When in doubt: FATAL if it could lock the user out or stop an update, else warn.
# Both run the command under eval, so quote it as ONE string (a joined string would pass vacuously).
# A failure prints the last lines the command said, a fatal one also an `::error title=Smoke FATAL::` annotation; the PASS lines come at the end in one
# collapsed group. Run order matters nowhere; every failure and warning is listed, exit 1 at the end only when a `check` failed.
# The helpers sit between the two marker lines so that tests/image/smoke-helpers.sh can source just them.
# --- helpers begin
fail=0
warned=0
passes=()
# What the failing command said (its last 15 lines, indented), so a failure names its cause (the extension that was missing, the file that was absent).
show() {
	if [[ -n "$1" ]]; then printf '%s\n' "$1" | tail -n 15 | sed 's/^/    | /'; fi
}
# PASS lines are collected and printed at the end in one collapsed log group, so FAIL and WARN lines are not buried among hundreds of passes.
check() { local out; if out=$( (eval "$2") 2>&1); then passes+=("PASS $1"); else
	echo "FAIL $1"
	show "${out}"
	echo "::error title=Smoke FATAL::$1"
	fail=1
fi; }
warn() { local out; if out=$( (eval "$2") 2>&1); then passes+=("PASS $1"); else
	echo "WARN $1"
	show "${out}"
	echo "::warning title=Smoke test::$1"
	warned=$((warned + 1))
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then echo "- WARN: $1" >>"${GITHUB_STEP_SUMMARY}"; fi
fi; }
pass_group() {
	echo "::group::${#passes[@]} check(s) passed"
	printf '%s\n' "${passes[@]}"
	echo "::endgroup::"
}
# The signature policy must really cover this image: a sigstoreSigned entry for the image's reference whose key file exists in the image, and the
# registries.d file that turns on the sigstore attachments (01-signature-policy.sh writes all three; a broken key path would fail every update on
# a real machine). SMOKE_ROOT is for the tests only.
policy_covers_image() {
	local r=${REF,,} root=${SMOKE_ROOT:-}
	local reg="${root}/etc/containers/registries.d/$(tr / - <<<"${r#*/}").yaml"
	python3 - "${r}" "${root}" <<'PY' || return 1
import json
import os
import sys

ref, root = sys.argv[1:]
entries = json.load(open(root + "/etc/containers/policy.json"))["transports"]["docker"][ref]
ok = any(e.get("type") == "sigstoreSigned" and os.path.isfile(root + e.get("keyPath", "/nonexistent")) for e in entries)
sys.exit(0 if ok else 1)
PY
	grep -Eq '^[[:space:]]+use-sigstore-attachments:[[:space:]]+true' "${reg}"
}
# --- helpers end

echo "== os-release (the Fedora release the base tag resolved to)"
cat /etc/os-release
echo "== enabled system units"
systemctl list-unit-files --state=enabled --no-legend --no-pager || true
echo "== enabled user units (global)"
systemctl --global list-unit-files --state=enabled --no-legend --no-pager || true
echo "== checks"

# ---- FATAL: boot, update, login, signature verification
check "a kernel and its initramfs are in the image" "ls /usr/lib/modules/*/vmlinuz >/dev/null && ls /usr/lib/modules/*/initramfs.img >/dev/null"
check "IMAGE_ID is octarine-os" "grep -qx 'IMAGE_ID=\"octarine-os\"' /usr/lib/os-release"
check "signature policy parses" "python3 -m json.tool /etc/containers/policy.json"
check "signature policy covers this image (sigstoreSigned entry, key file present, registries.d attachments on)" "policy_covers_image"
check "sudo keeps a wheel rule" "grep -qE \"^%wheel[[:space:]]\" /etc/sudoers"
check "sudo PAM keeps the password fallback" "grep -qE \"^auth[[:space:]]+include[[:space:]]+system-auth\" /etc/pam.d/sudo"
check "polkit PAM keeps the password fallback" "grep -qE \"^auth[[:space:]]+include[[:space:]]+system-auth\" /etc/pam.d/polkit-1"
check "pam_u2f module present" "test -e /usr/lib64/security/pam_u2f.so"
check "sudoers valid" "visudo -c"
check "sudoers fragment valid" "visudo -c -f /etc/sudoers.d/10-timestamp-timeout"
check "firewalld config valid" "firewall-offline-cmd --check-config"
check "update unit rpm-ostreed-automatic.timer exists" "systemctl cat rpm-ostreed-automatic.timer"
for p in gdm gnome-shell mutter systemd; do check "package $p" "rpm -q $p"; done

# ---- WARN from here on. Prebuilt binaries (the octarine-bins image: scx, extest, ghostty): installed only; the ldd checks are install-binaries.sh's
warn "schedulers.tsv manifest shipped and not empty" "test -s /usr/share/octarine-os/schedulers.tsv"
for n in $(cut -f1 /usr/share/octarine-os/schedulers.tsv) ghostty; do
	warn "$n is executable and has no undefined symbol against this image (ldd -r)" "test -x /usr/bin/$n && out=\$(ldd -r /usr/bin/$n 2>&1) && ! grep -qi \"undefined symbol\" <<<\"\$out\""
done
echo "== libraries the shipped binaries link: the builder (BUILDINFO of the binaries image) next to this image"
for p in glibc gtk4 libadwaita gtk4-layer-shell; do echo "  image: $p $(rpm -q --qf %{VERSION}-%{RELEASE} $p 2>/dev/null || echo not installed)"; done
grep -hiE "^(glibc|gtk4|libadwaita|gtk4-layer-shell)" /usr/share/licenses/octarine-binaries/*/BUILDINFO 2>/dev/null | sed "s/^/  builder: /" || true
warn "extest ships a 32-bit and a 64-bit executable library" "file -L /usr/lib/extest/lib/libextest.so | grep -q \"ELF 32-bit\" && file -L /usr/lib/extest/lib64/libextest.so | grep -q \"ELF 64-bit\" && test -x /usr/lib/extest/lib/libextest.so && test -x /usr/lib/extest/lib64/libextest.so"
warn "scheduler units: the template and the polkit rule ship, the helpers and the GameMode hooks are executable" "test -f /usr/lib/systemd/system/scx@.service && test -f /usr/share/polkit-1/rules.d/50-octarine-scx.rules && for f in scx-preflight scx-wait-idle scx-run scx-verify gamemode-start gamemode-end; do test -x /usr/libexec/octarine-os/\$f || exit 1; done"
warn "no scheduler is enabled or started by the image (preset disables, no wants link)" "grep -qx \"disable scx@\\*.service\" /usr/lib/systemd/system-preset/00-octarine-scx.preset && ! ls /etc/systemd/system/*.wants/ 2>/dev/null | grep -q ^scx@"
warn "ghostty: installed with its desktop file, an icon the hicolor cache lists and a working --version" "test -x /usr/bin/ghostty && test -f /usr/share/applications/com.mitchellh.ghostty.desktop && test -f /usr/share/icons/hicolor/256x256/apps/com.mitchellh.ghostty.png && grep -aq com.mitchellh.ghostty /usr/share/icons/hicolor/icon-theme.cache && /usr/bin/ghostty --version >/dev/null"
warn "source and build records ship for every binary component" "for i in scx extest ghostty; do test -s /usr/share/licenses/octarine-binaries/\$i/SOURCE && test -s /usr/share/licenses/octarine-binaries/\$i/BUILDINFO || exit 1; done"
# Streaming hosts (the Sunshine Flatpak, Steam Remote Play): uinput access, the uhid module and the virtual-gamepad device rules are image files of our own
warn "streaming input files exist (udev rules for uinput, uhid and virtual gamepads, modules-load uhid)" "test -s /usr/lib/udev/rules.d/60-octarine-streaming-input.rules && grep -qx uhid /usr/lib/modules-load.d/60-octarine-streaming-input.conf"
echo "== binaries components skipped (octarine-bins ships them, this image has no reader yet; absent is good)"
cat /usr/share/octarine-os/binaries-skipped 2>/dev/null || true
# sunshine is skipped on purpose (2026-12-20: the Flatpak is used, the image installs no native Sunshine), so it does not count
warn "no octarine-bins component was skipped as unknown ($(cat /usr/share/octarine-os/binaries-skipped 2>/dev/null | tr '\n' ' ')): add its reader to install-binaries.sh" "! grep -vx sunshine /usr/share/octarine-os/binaries-skipped"

# ---- Services
# pcp is an optional package: its units are enabled only when it is installed
warn "pcp units enabled when pcp is installed" "! rpm -q pcp || (systemctl is-enabled pmcd.service && systemctl is-enabled pmlogger.service)"
warn "brew: brew-setup.service and brew-update.timer enabled, brew-upgrade.timer disabled, tarball shipped" "systemctl is-enabled brew-setup.service && systemctl is-enabled brew-update.timer && ! systemctl is-enabled brew-upgrade.timer && test -s /usr/share/homebrew.tar.zst"
warn "enabled (global) podman.socket" "systemctl --global is-enabled podman.socket"
warn "staged automatic image updates are on by default (ujust toggle-updates is the user switch)" "systemctl is-enabled rpm-ostreed-automatic.timer && grep -qx AutomaticUpdatePolicy=stage /etc/rpm-ostreed.conf"
warn "mcelog is not masked and has the Intel-only drop-in" "! systemctl is-enabled mcelog.service 2>&1 | grep -qx masked && grep -q GenuineIntel /usr/lib/systemd/system/mcelog.service.d/50-octarine-intel-only.conf"
warn "automatic update retry drop-in: bounded on-failure restart" "grep -qx Restart=on-failure /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/50-octarine-retry.conf && grep -qx RestartSec=60 /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/50-octarine-retry.conf && grep -qx StartLimitBurst=5 /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/50-octarine-retry.conf"
warn "automatic update service waits for the network (base drop-in) and NetworkManager-wait-online is enabled" "grep -q After=network-online.target /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/override.conf && systemctl is-enabled NetworkManager-wait-online.service"
nounit=""
for u in flatpak-system-update.timer brew-update.timer brew-upgrade.timer; do systemctl cat $u >/dev/null 2>&1 || nounit="$nounit $u"; done
for u in flatpak-user-update.timer octarine-distrobox-upgrade.timer octarine-distrobox-upgrade.service; do test -f /usr/lib/systemd/user/$u || nounit="$nounit $u"; done
warn "update units exist (missing:${nounit:- none})" "test -z \"$nounit\""
# The Cockpit web service is a container started by a Quadlet (ucore style): the RPM web service must not come back, the units ship and stay off
warn "snapper: the .snapshots paths of /opt, /srv, /root, /usr/local and their /var targets are labeled snapperd_data_t (octarine-local.cil)" "for d in /opt /srv /root /usr/local /var/opt /var/srv /var/roothome /var/usrlocal; do matchpathcon \"\$d/.snapshots\" | grep -q snapperd_data_t || exit 1; done"
warn "cockpit: no cockpit-ws RPM, the Quadlet ships with the floating ws image and registry auto-update, cockpit.service wants it, service and socket stay off" "! rpm -q cockpit-ws && grep -qx 'Image=quay.io/cockpit/ws:latest' /usr/share/containers/systemd/cockpit-ws.container && grep -qx 'AutoUpdate=registry' /usr/share/containers/systemd/cockpit-ws.container && grep -qx 'Wants=cockpit-ws.service' /usr/lib/systemd/system/cockpit.service && ! systemctl is-enabled cockpit.service 2>/dev/null && ! systemctl is-enabled cockpit.socket 2>/dev/null"

# ---- Packages. The REQUIRED list is one strict dnf5 transaction that already fails the build for a missing name, so a miss here is only drift: warn.
# The vendor check is the OS's own policy (required packages come from Fedora itself; a base that rebuilds a package under another vendor string is drift).
WARN_PKGS="pipewire flatpak distrobox wireplumber ptyxis tailscale zsh gcc gcc-c++ make binutils snapper fuse-libs gnome-shell-extension-user-theme borgbackup steam-devices jq skopeo solaar-udev"
missing=""
badvendor=""
for p in gdm gnome-shell mutter systemd ${WARN_PKGS}; do
	if ! rpm -q "$p" >/dev/null 2>&1; then
		missing="${missing} $p"
	elif [[ "$(rpm -q --qf '%{VENDOR}' "$p")" != "Fedora Project" ]]; then
		badvendor="${badvendor} $p"
	fi
done
warn "required packages are installed (missing:${missing:- none})" "test -z \"${missing}\""
warn "required packages have vendor Fedora Project (other vendor:${badvendor:- none})" "test -z \"${badvendor}\""
unwanted=""
for p in firefox gnome-software toolbox kernel-devel; do ! rpm -q "$p" >/dev/null 2>&1 || unwanted="${unwanted} $p"; done
warn "packages removed by the build are absent (still installed:${unwanted:- none})" "test -z \"${unwanted}\""
# Optional packages (VM-hosting set for `ujust virthost-setup`, host gaming tools): one warn naming what is missing (the build also lists them in optional-packages-missing)
optmissing=""
for p in libvirt qemu-kvm virt-install swtpm edk2-ovmf gamescope mangohud gamemode; do rpm -q "$p" >/dev/null 2>&1 || optmissing="${optmissing} $p"; done
warn "VM-hosting and gaming packages are installed (missing:${optmissing:- none})" "test -z \"${optmissing}\""
echo "== optional packages missing (written by the octarine-bins installer through build.sh, empty is good)"
cat /usr/share/octarine-os/optional-packages-missing 2>/dev/null || true
warn "the build recorded no missing optional package ($(tr '\n' ' ' </usr/share/octarine-os/optional-packages-missing 2>/dev/null))" "! test -s /usr/share/octarine-os/optional-packages-missing"
# OPTIONAL packages (optional-fedora.txt and optional-negativo17.txt of the pinned octarine-bins image): informational only
for p in gstreamer1-plugins-bad gstreamer1-plugins-ugly fish gum niri noctalia btrfs-assistant nautilus-python wtype socat gnome-shell-extension-gsconnect gnome-shell-extension-appindicator gnome-shell-extension-auto-move-windows \
	gnome-shell-extension-caffeine gnome-shell-extension-dash-to-dock gpaste gnome-shell-extension-gpaste \
	nautilus-gsconnect cockpit-system cockpit-podman cockpit-storaged cockpit-networkmanager \
	cockpit-ostree cockpit-selinux cockpit-files cockpit-packagekit cockpit-sosreport cockpit-kdump \
	pcp python3-pcp powertop iotop-c lm_sensors usbip podman-compose kind podman-docker podman-tui \
	restic rclone guestfs-tools libguestfs \
	libguestfs-xfs virt-v2v; do
	if rpm -q $p >/dev/null 2>&1; then echo "INFO optional package $p installed"; else echo "INFO optional package $p NOT installed"; fi
done
warn "the virthost-setup recipe file ships and the main justfile imports it" "test -s /usr/share/ublue-os/just/75-octarine-virthost.just && grep -qF 75-octarine-virthost.just /usr/share/ublue-os/justfile"
# Host gamescope only (the Flatpak gamescope extension cannot use file capabilities): 11-gamescope-caps.sh sets CAP_SYS_NICE when the optional package is installed
if rpm -q gamescope >/dev/null 2>&1; then
	warn "gamescope has CAP_SYS_NICE" "getcap /usr/bin/gamescope | grep -q cap_sys_nice"
fi
warn "the image's /etc/gamemode.ini ships next to the package's own (the /etc copy wins)" "test -s /etc/gamemode.ini"
# removed from the image (2026-11-13): the owner installs these as user extensions; they must not be shipped
warn "Just Perfection, ddterm and Freon are not shipped (packages and extension directories)" "! rpm -q gnome-shell-extension-just-perfection gnome-shell-extension-ddterm gnome-shell-extension-freon >/dev/null 2>&1 && ! ls -d /usr/share/gnome-shell/extensions/just-perfection-desktop@just-perfection /usr/share/gnome-shell/extensions/ddterm@amezin.github.com /usr/share/gnome-shell/extensions/freon@UshakovVasilii_Github.yahoo.com >/dev/null 2>&1"
warn "zsh login files source /etc/profile (brew.sh relies on it)" "grep -q /etc/profile /etc/zprofile"

# ---- Release, identity, boot
warn "release is the Fedora family (ID=fedora, or ID=fedora-remix with ID_LIKE fedora: the base became Fedora Remix on 2026-12-15)" "( . /etc/os-release; [ \"\$ID\" = fedora ] || { [ \"\$ID\" = fedora-remix ] && case \" \$ID_LIKE \" in *\" fedora \"*) true;; *) false;; esac; } )"
warn "release matches a numeric base tag ($BASE_TAG)" "case \"$BASE_TAG\" in [0-9]*) grep -qx \"VERSION_ID=$BASE_TAG\" /etc/os-release;; esac"
warn "boot and hardware files exist (the Scarlett WirePlumber drop-in, sshd key-pair-only hardening)" "test -s /usr/share/wireplumber/wireplumber.conf.d/51-scarlett-buffer.conf && grep -qx 'AuthenticationMethods publickey' /etc/ssh/sshd_config.d/45-hardening.conf"
warn "systemd-remount-fs.service is masked (it fails on the read-only composefs root)" "[ \"\$(readlink /etc/systemd/system/systemd-remount-fs.service)\" = /dev/null ]"
warn "user units grub-boot-success.service and .timer are masked (/boot is read-only)" "[ \"\$(readlink /etc/systemd/user/grub-boot-success.service)\" = /dev/null ] && [ \"\$(readlink /etc/systemd/user/grub-boot-success.timer)\" = /dev/null ]"
warn "initramfs holds the watermark" "lsinitrd /usr/lib/modules/*/initramfs.img | grep -qF usr/share/plymouth/themes/octarine/watermark.png"
warn "GDM logo override compiled" "GSETTINGS_BACKEND=memory gsettings --schemadir /usr/share/glib-2.0/schemas get org.gnome.login-screen logo | grep -qF octarine-logo.png"
warn "plymouth watermark is ours" "cmp /usr/share/plymouth/themes/octarine/watermark.png /usr/share/octarine-os/logo/octarine-logo.png"

# ---- Toolbox definitions
warn "dev-toolbox definition" "grep -q \"^\\[dev-toolbox\\]\" /usr/share/ublue-os/distrobox/dev-toolbox.ini"
warn "dev-toolbox definition has no per-user keys" "! grep -qE \"^(exported_bins|home)\" /usr/share/ublue-os/distrobox/dev-toolbox.ini"
warn "rocm toolbox definition and the box-export helper" "grep -q \"^\\[rocm\\]\" /usr/share/ublue-os/distrobox/rocm.ini && grep -q additional_packages /usr/share/ublue-os/distrobox/rocm.ini && test -s /usr/share/octarine-os/lib/box-export.sh"
warn "gaming toolbox definition" "grep -q \"^\\[gaming\\]\" /usr/share/ublue-os/distrobox/gaming.ini"
warn "gaming toolbox isolates its home" "grep -qx ISOLATED_HOME=true /usr/share/ublue-os/distrobox/gaming.conf"
warn "dev-toolbox settings" "grep -q ^TOOLS= /usr/share/ublue-os/distrobox/dev-toolbox.conf"

# ---- Desktop defaults
warn "dconf profile lists the distro database" "grep -qx system-db:distro /etc/dconf/profile/user"
warn "dconf distro database holds the enabled extensions (dconf update ran over our keyfile)" "grep -aq enabled-extensions /etc/dconf/db/distro"
warn "every extension enabled by default is shipped (directory in the image), or the build recorded a missing optional package" "for u in \$(grep ^enabled-extensions= /etc/dconf/db/distro.d/90-octarine-os | grep -o \"[A-Za-z0-9._-]*@[A-Za-z0-9._-]*\"); do test -d /usr/share/gnome-shell/extensions/\$u || test -s /usr/share/octarine-os/optional-packages-missing || exit 1; done"
warn "dconf distro database holds the 45-minute idle and lock defaults, and the motd skips root" "grep -aq idle-delay /etc/dconf/db/distro && grep -aq lock-delay /etc/dconf/db/distro && grep -q 'id -u' /usr/libexec/octarine-os/motd"
warn "the fastfetch default configuration parses as JSON once the full-line // comments are removed" "grep -vE '^[[:space:]]*//' /etc/xdg/fastfetch/config.jsonc | jq -e ."
for f in /usr/share/fish/vendor_conf.d/octarine-os-*.fish /usr/share/fish/vendor_functions.d/y.fish; do
	warn "fish accepts $f" "fish --no-execute $f"
done
warn "niri config parts shipped (/etc/niri)" "test -s /etc/niri/config.kdl && test -s /etc/niri/40-binds.kdl && test -s /etc/niri/50-noctalia.kdl && test -s /etc/niri/35-gestures.kdl && test -s /etc/niri/45-workspaces.kdl && test -s /etc/niri/60-window-rules.kdl"
warn "niri-setup source files shipped" "test -s /usr/share/octarine-os/niri-setup/niri-portals.conf && test -s /usr/share/octarine-os/niri-setup/10-octarine-os.toml && test -s /usr/share/octarine-os/niri-setup/keybinds/standard.kdl.in && test -s /usr/share/octarine-os/niri-setup/keybinds/compact.kdl.in && test -s /usr/share/octarine-os/niri-setup/keybinds/hhkb.kdl.in"
warn "niri accepts the shipped config when niri is installed" "! command -v niri || niri validate -c /etc/niri/config.kdl"
warn "flatpak preinstall lists (gnome and the owner's own)" "test -s /usr/share/flatpak/preinstall.d/gnome.preinstall && test -s /usr/share/flatpak/preinstall.d/kevin.preinstall"

# ---- ujust recipes (the assembled justfile)
summary=$(just --justfile /usr/share/ublue-os/justfile --summary 2>&1)
warn "the assembled justfile parses (just --summary)" "just --justfile /usr/share/ublue-os/justfile --summary"
norecipe=""
for r in switch-image toggle-updates update luks-tpm-unlock toggle-motd toggle-user-motd; do printf "%s\n" $summary | grep -qx -- "$r" || norecipe="${norecipe} $r"; done
warn "assembled justfile lists the image recipes (missing:${norecipe:- none}), toggle-user-motd exactly once" "test -z \"${norecipe}\" && test \$(printf \"%s\\n\" \$summary | grep -cx -- toggle-user-motd) = 1"
warn "the experimental second launcher runs and lists the image own recipes without a base file import" "test -x /usr/bin/ojust && /usr/bin/ojust --list | grep -q toggle-motd && /usr/bin/ojust --list | grep -q niri-setup && ! grep -E ^import /usr/share/octarine-os/justfile | grep -q -- -base.just"
warn "the base 00-default.just is kept as 00-default-base.just and ours imports it" "test -s /usr/share/ublue-os/just/00-default-base.just && grep -qF 00-default-base.just /usr/share/ublue-os/just/00-default.just"
warn "one motd script (executable) and the profile.d hook that calls it, interactive shells only" "test -x /usr/libexec/octarine-os/motd && grep -qF /usr/libexec/octarine-os/motd /etc/profile.d/user-motd.sh && grep -qF \"*i*)\" /etc/profile.d/user-motd.sh"

pass_group
echo "== result: ${warned} warning(s), $([[ ${fail} == 0 ]] && echo 'no fatal failure' || echo 'FATAL FAILURE')"
exit $fail
