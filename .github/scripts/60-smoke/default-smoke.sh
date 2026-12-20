#!/usr/bin/env bash
# Smoke test of the default octarine-os image, run INSIDE the freshly built image (build.yml mounts this
# file and runs it with bash).
#
# Environment: REF (registry path of the image, for the signature policy), BASE_TAG (the base tag the build resolved).
# Two tiers (Kevin, 2026-12-20, after the daily build of 2026-12-15 failed on an exact os-release ID and a GNOME extension the changed
# base no longer shipped; both are cosmetics):
#   `check "<description>" "<command>"`  FATAL: a failure fails the build. Only what would leave a machine that cannot boot, cannot update,
#                                         locks the user out (sudo, polkit, PAM) or breaks the signature policy.
#   `warn  "<description>" "<command>"`  NON-FATAL: prints WARN and a GitHub `::warning::` annotation (and a line in $GITHUB_STEP_SUMMARY when
#                                         that variable is set; build.yml does not pass it into the container but copies the WARN and FAIL
#                                         lines of the output into the job summary itself), never sets `fail`. For everything that only reflects the base's or a third
#                                         party's cosmetics or drift. When in doubt: FATAL if it could lock the user out or stop an update, else warn.
# Both run the command under eval, so quote it as ONE string (tests/check-call-shape.sh guards joined strings, which would pass vacuously).
# Run order matters nowhere; every failure and warning is listed, exit 1 at the end only when a `check` failed.
# The helpers sit between the two marker lines so that tests/image/smoke-helpers.sh can source just them.
# --- helpers begin
fail=0
warned=0
check() { if (eval "$2") >/dev/null 2>&1; then echo "PASS $1"; else
	echo "FAIL $1"
	fail=1
fi; }
warn() { if (eval "$2") >/dev/null 2>&1; then echo "PASS $1"; else
	echo "WARN $1"
	echo "::warning title=Smoke test::$1"
	warned=$((warned + 1))
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then echo "- WARN: $1" >>"${GITHUB_STEP_SUMMARY}"; fi
fi; }
# --- helpers end

echo "== os-release (the Fedora release the base tag resolved to)"
cat /etc/os-release
echo "== enabled system units"
systemctl list-unit-files --state=enabled --no-legend --no-pager || true
echo "== enabled user units (global)"
systemctl --global list-unit-files --state=enabled --no-legend --no-pager || true
echo "== checks"

warn "no flatpak-preinstall.service enabled (the recipe replaces it)" "! systemctl is-enabled flatpak-preinstall.service 2>/dev/null"
# prebuilt binaries (the pinned octarine-bins image: scx, extest, ghostty): installed only; whether a scheduler loads is for a real machine to say
warn "schedulers.tsv manifest shipped and not empty" "test -s /usr/share/octarine-os/schedulers.tsv"
for n in $(cut -f1 /usr/share/octarine-os/schedulers.tsv); do
	warn "scheduler $n is executable and runs --version" "test -x /usr/bin/$n && /usr/bin/$n --version"
	warn "scheduler $n resolves every shared library (ldd shows no not found)" "out=\$(ldd /usr/bin/$n) && ! grep -q \"not found\" <<<\"\$out\""
	warn "scheduler $n has no undefined symbol against this image (ldd -r)" "out=\$(ldd -r /usr/bin/$n 2>&1) && ! grep -qi \"undefined symbol\" <<<\"\$out\""
done
warn "ghostty: no undefined symbol against this image (ldd -r)" "out=\$(ldd -r /usr/bin/ghostty 2>&1) && ! grep -qi \"undefined symbol\" <<<\"\$out\""
echo "== libraries the shipped binaries link: the builder (BUILDINFO of the binaries image) next to this image"
for p in glibc gtk4 libadwaita gtk4-layer-shell; do echo "  image: $p $(rpm -q --qf %{VERSION}-%{RELEASE} $p 2>/dev/null || echo not installed)"; done
grep -hiE "^(glibc|gtk4|libadwaita|gtk4-layer-shell)" /usr/share/licenses/octarine-binaries/*/BUILDINFO 2>/dev/null | sed "s/^/  builder: /" || true
warn "extest 32-bit library is a 32-bit ELF" "file -L /usr/lib/extest/lib/libextest.so | grep -q \"ELF 32-bit\""
warn "extest 64-bit library is a 64-bit ELF" "file -L /usr/lib/extest/lib64/libextest.so | grep -q \"ELF 64-bit\""
warn "extest libraries are executable files" "test -x /usr/lib/extest/lib/libextest.so && test -x /usr/lib/extest/lib64/libextest.so"
warn "GPL-2.0 text ships with the schedulers" "grep -rqF \"GNU GENERAL PUBLIC LICENSE\" /usr/share/licenses/octarine-binaries/scx"
warn "MIT text ships with extest" "grep -rqF \"MIT License\" /usr/share/licenses/octarine-binaries/extest"
warn "scheduler units: the template and the polkit rule ship, the helpers and the GameMode hooks are executable" "test -f /usr/lib/systemd/system/scx@.service && test -f /usr/share/polkit-1/rules.d/50-octarine-scx.rules && for f in scx-preflight scx-wait-idle scx-run scx-verify gamemode-start gamemode-end; do test -x /usr/libexec/octarine-os/\$f || exit 1; done"
warn "polkit rule: generated from the registry (every instance in the unit regex, no generic character class) and the scx@ template it depends on exists" "test -f /usr/lib/systemd/system/scx@.service && ! grep -q A-Za-z0-9 /usr/share/polkit-1/rules.d/50-octarine-scx.rules && for c in /usr/share/octarine-os/schedulers.d/*.conf; do i=\$(basename \$c .conf); grep -Eq \"scx@.*[(|]\$i[|)]\" /usr/share/polkit-1/rules.d/50-octarine-scx.rules || exit 1; done"
warn "scheduler registry: one file per manifest line, every instance has a conflicts drop-in" "test \"\$(ls /usr/share/octarine-os/schedulers.d | wc -l)\" = \"\$(wc -l < /usr/share/octarine-os/schedulers.tsv)\" && for c in /usr/share/octarine-os/schedulers.d/*.conf; do i=\$(basename \$c .conf); test -s /usr/lib/systemd/system/scx@\$i.service.d/10-conflicts.conf || exit 1; done"
warn "no scheduler is enabled or started by the image (preset disables, no wants link)" "grep -qx \"disable scx@\\*.service\" /usr/lib/systemd/system-preset/00-octarine-scx.preset && ! ls /etc/systemd/system/*.wants/ 2>/dev/null | grep -q ^scx@"
warn "ghostty: installed with its desktop file, an icon the hicolor cache lists, a working --version and its libraries resolved" "test -x /usr/bin/ghostty && test -f /usr/share/applications/com.mitchellh.ghostty.desktop && test -f /usr/share/icons/hicolor/256x256/apps/com.mitchellh.ghostty.png && grep -aq com.mitchellh.ghostty /usr/share/icons/hicolor/icon-theme.cache && /usr/bin/ghostty --version >/dev/null && out=\$(ldd /usr/bin/ghostty) && ! grep -q \"not found\" <<<\"\$out\""
warn "source and build records ship for every binary component" "for i in scx extest ghostty; do test -s /usr/share/licenses/octarine-binaries/\$i/SOURCE && test -s /usr/share/licenses/octarine-binaries/\$i/BUILDINFO || exit 1; done"
# pcp is an optional package: its units are enabled only when it is installed
warn "pcp units enabled when pcp is installed" "! rpm -q pcp || (systemctl is-enabled pmcd.service && systemctl is-enabled pmlogger.service)"
warn "local SELinux module octarine-local is installed and still carries the PCP read rule" "semodule -l | grep -qx octarine-local && cd \$(mktemp -d) && semodule -E octarine-local && grep -q \"allow pcp_pmlogger_t systemd_nsresourced_runtime_t\" octarine-local.cil"
warn "enabled brew-setup.service" "systemctl is-enabled brew-setup.service"
warn "enabled brew-update.timer" "systemctl is-enabled brew-update.timer"
warn "brew-upgrade.timer stays disabled" "! systemctl is-enabled brew-upgrade.timer"
warn "brew tarball present" "test -s /usr/share/homebrew.tar.zst"
warn "brew profile script present" "test -f /etc/profile.d/brew.sh"
warn "enabled (global) podman.socket" "systemctl --global is-enabled podman.socket"

# REQUIRED packages (required-fedora.txt of the pinned octarine-bins image, one strict dnf5 transaction): a missing one fails the build. This list repeats that file by hand (the lists
# are not in this image); the vendor check below is the OS's own policy and stays here
# FATAL: the desktop, the audio stack, systemd, flatpak, distrobox, the security-key PAM module and the four compilers (a missing one cannot boot or work);
# the rest of the strict list is installed by one strict transaction that already fails the build, so a miss here is only drift: warn.
CRITICAL="gdm gnome-shell mutter pipewire systemd flatpak distrobox pam-u2f gcc gcc-c++ make binutils"
NONCRITICAL="wireplumber ptyxis snapper fuse-libs tailscale gnome-shell-extension-user-theme borgbackup steam-devices zsh jq skopeo solaar-udev"
for p in $CRITICAL; do check "package $p" "rpm -q $p"; done
for p in $NONCRITICAL; do warn "package $p" "rpm -q $p"; done
for p in $CRITICAL $NONCRITICAL; do
	# standing policy: required packages come from Fedora itself (outside repos only in optional lists); a base that rebuilds a package under another vendor string is drift, not a broken image
	warn "critical package $p has vendor Fedora Project" "test \"\$(rpm -q --qf %{VENDOR} $p)\" = \"Fedora Project\""
done
# Solaar is not in the image; solaar-udev keeps the Logitech device permissions (including uinput) for a Solaar Flatpak the user installs
warn "the Solaar GUI package is NOT installed" "! rpm -q solaar"
warn "solaar-udev rules are present and carry the uinput line" "grep -q uinput /usr/lib/udev/rules.d/42-logitech-unify-permissions.rules"
# The VM-hosting set (optional list, packages/default/optional-fedora.txt): `ujust virthost-setup` needs libvirt; a missing optional package is also in optional-packages-missing
for p in libvirt qemu-kvm virt-install swtpm edk2-ovmf; do
	warn "VM-hosting package $p is installed (optional list)" "rpm -q $p"
done
warn "the virthost-setup recipe file ships and the main justfile imports it" "test -s /usr/share/ublue-os/just/75-octarine-virthost.just && grep -qF 75-octarine-virthost.just /usr/share/ublue-os/justfile"
warn "libguestfs tools stay (guestfish)" "rpm -q guestfs-tools"
# The Cockpit web service is a container started by a Quadlet (ucore style): the RPM web service must not come back, the units ship and stay off
warn "cockpit-ws RPM is NOT installed (the web service is a container)" "! rpm -q cockpit-ws"
warn "cockpit-ws Quadlet ships with the floating ws image and registry auto-update" "grep -qx 'Image=quay.io/cockpit/ws:latest' /usr/share/containers/systemd/cockpit-ws.container && grep -qx 'AutoUpdate=registry' /usr/share/containers/systemd/cockpit-ws.container"
warn "cockpit.service ships and starts cockpit-ws.service" "grep -qx 'Wants=cockpit-ws.service' /usr/lib/systemd/system/cockpit.service"
warn "cockpit.service and cockpit.socket are not enabled by default" "! systemctl is-enabled cockpit.service 2>/dev/null && ! systemctl is-enabled cockpit.socket 2>/dev/null"
# OPTIONAL packages (optional-fedora.txt and optional-negativo17.txt of the pinned octarine-bins image): informational only, never fail (the missing list is reported below)
for p in gstreamer1-plugins-bad gstreamer1-plugins-ugly fish gum niri noctalia btrfs-assistant nautilus-python wtype socat gnome-shell-extension-gsconnect gnome-shell-extension-appindicator gnome-shell-extension-auto-move-windows \
	gnome-shell-extension-caffeine gnome-shell-extension-dash-to-dock gpaste gnome-shell-extension-gpaste \
	nautilus-gsconnect cockpit-system cockpit-podman cockpit-storaged cockpit-networkmanager \
	cockpit-ostree cockpit-selinux cockpit-files cockpit-packagekit cockpit-sosreport cockpit-kdump \
	pcp python3-pcp powertop iotop-c lm_sensors usbip podman-compose kind podman-docker podman-tui \
	restic rclone guestfs-tools libguestfs \
	libguestfs-xfs virt-v2v; do
	if rpm -q $p >/dev/null 2>&1; then echo "INFO optional package $p installed"; else echo "INFO optional package $p NOT installed"; fi
done
# Gaming packages (optional list, host side; Steam itself is the Flatpak): a miss is cosmetic for boot and updates, so warn. The image's own GameMode config in /etc must win over the package's
for p in gamescope mangohud gamemode; do
	warn "gaming package $p is installed (optional list)" "rpm -q $p"
done
warn "gamemoded and gamemoderun are present" "command -v gamemoded && command -v gamemoderun"
warn "the image's /etc/gamemode.ini ships next to the package's own (the /etc copy wins)" "test -s /etc/gamemode.ini"
# GPaste (optional, shipped but not enabled): when installed, the extension directory, its UUID and the compiled schema must be there
if rpm -q gnome-shell-extension-gpaste >/dev/null 2>&1; then
	warn "GPaste extension directory and UUID" "grep -qF GPaste@gnome-shell-extensions.gnome.org /usr/share/gnome-shell/extensions/GPaste@gnome-shell-extensions.gnome.org/metadata.json"
	warn "GPaste schema compiled" "GSETTINGS_BACKEND=memory gsettings --schemadir /usr/share/glib-2.0/schemas get org.gnome.GPaste show-history | grep -q Alt"
	warn "GPaste daemon is D-Bus activated" "test -f /usr/share/dbus-1/services/org.gnome.GPaste.service"
else
	echo "INFO GPaste not installed (listed in optional-packages-missing)"
fi
# removed from the image (2026-11-13): the owner installs these as user extensions; they must not be shipped
warn "Just Perfection, ddterm and Freon are not shipped (packages and extension directories)" "! rpm -q gnome-shell-extension-just-perfection gnome-shell-extension-ddterm gnome-shell-extension-freon >/dev/null 2>&1 && ! ls -d /usr/share/gnome-shell/extensions/just-perfection-desktop@just-perfection /usr/share/gnome-shell/extensions/ddterm@amezin.github.com /usr/share/gnome-shell/extensions/freon@UshakovVasilii_Github.yahoo.com >/dev/null 2>&1"
echo "== optional packages missing (written by the octarine-bins installer through build.sh, empty is good)"
cat /usr/share/octarine-os/optional-packages-missing 2>/dev/null || true
warn "optional-packages-missing file exists" "test -f /usr/share/octarine-os/optional-packages-missing"
echo "== binaries components skipped (octarine-bins ships them, this image has no reader yet; absent is good)"
cat /usr/share/octarine-os/binaries-skipped 2>/dev/null || true
warn "no octarine-bins component was skipped as unknown ($(cat /usr/share/octarine-os/binaries-skipped 2>/dev/null | tr '\n' ' ')): add its reader to install-binaries.sh" "! test -s /usr/share/octarine-os/binaries-skipped"
# Sunshine (octarine-bins component; installed only when the binaries image carries it, so its license directory is the marker). Warn, never fatal: a
# missing capability breaks KMS capture only, a missing file breaks game streaming only, neither stops boot or updates.
if test -d /usr/share/licenses/octarine-binaries/sunshine; then
	warn "sunshine binary and user unit are installed" "test -x /usr/bin/sunshine && test -f /usr/lib/systemd/user/app-dev.lizardbyte.app.Sunshine.service"
	warn "sunshine udev rules and modules-load file are installed" "test -f /usr/lib/udev/rules.d/60-sunshine.rules && test -f /usr/lib/modules-load.d/60-sunshine.conf"
	warn "sunshine has its file capabilities (cap_sys_admin, cap_sys_nice: KMS capture)" "getcap /usr/bin/sunshine | grep cap_sys_admin | grep -q cap_sys_nice"
else
	echo "INFO sunshine not in the binaries image (installed once octarine-bins promotes it)"
fi
warn "zsh login files source /etc/profile (brew.sh relies on it)" "grep -q /etc/profile /etc/zprofile"
warn "skel zshrc" "test -s /etc/skel/.zshrc"
check "sudo keeps a wheel rule" "grep -qE \"^%wheel[[:space:]]\" /etc/sudoers"
check "sudo PAM keeps the password fallback" "grep -qE \"^auth[[:space:]]+include[[:space:]]+system-auth\" /etc/pam.d/sudo"
check "polkit PAM keeps the password fallback" "grep -qE \"^auth[[:space:]]+include[[:space:]]+system-auth\" /etc/pam.d/polkit-1"
check "pam_u2f module present" "test -e /usr/lib64/security/pam_u2f.so"
warn "firefox removed" "! rpm -q firefox"
warn "toolbox removed" "! rpm -q toolbox"
check "distrobox present" "rpm -q distrobox"
warn "gnome-software removed" "! rpm -q gnome-software"
warn "kernel-devel is not installed (05-override-install.sh)" "! rpm -q kernel-devel"
warn "package fwupd still installed" "rpm -q fwupd"
warn "Bazaar in the preinstall list" "grep -qF \"[Flatpak Preinstall io.github.kolunmi.Bazaar]\" /usr/share/flatpak/preinstall.d/tools.preinstall"
warn "image version format" "grep -qE '^IMAGE_VERSION=\"[0-9]{8}-[0-9a-f]{7,}\"\$' /etc/os-release"
warn "pretty name has name and image id" "grep -qE '^PRETTY_NAME=\"octarineOS \([0-9]{8}-[0-9a-f]{7,}\)\"\$' /etc/os-release"

check "signature policy parses" "python3 -m json.tool /etc/containers/policy.json"
check "signature policy covers this image" "grep -q $REF /etc/containers/policy.json"
warn "release is the Fedora family (ID=fedora, or ID=fedora-remix with ID_LIKE fedora: the base became Fedora Remix on 2026-12-15)" "( . /etc/os-release; [ \"\$ID\" = fedora ] || { [ \"\$ID\" = fedora-remix ] && case \" \$ID_LIKE \" in *\" fedora \"*) true;; *) false;; esac; } )"
warn "release matches a numeric base tag ($BASE_TAG)" "case \"$BASE_TAG\" in [0-9]*) grep -qx \"VERSION_ID=$BASE_TAG\" /etc/os-release;; esac"
check "sudoers valid" "visudo -c"
check "sudoers fragment valid" "visudo -c -f /etc/sudoers.d/10-timestamp-timeout"
check "firewalld config valid" "firewall-offline-cmd --check-config"
warn "no image ships an iommu kernel argument (it is opt-in: ujust virthost-setup; any kargs.d file mentioning iommu fails)" "! grep -rqs iommu /usr/lib/bootc/kargs.d"
warn "dev-toolbox definition" "grep -q \"^\\[dev-toolbox\\]\" /usr/share/ublue-os/distrobox/dev-toolbox.ini"
warn "dev-toolbox definition has no per-user keys" "! grep -qE \"^(exported_bins|home)\" /usr/share/ublue-os/distrobox/dev-toolbox.ini"
warn "rocm toolbox definition and the box-export helper" "grep -q \"^\\[rocm\\]\" /usr/share/ublue-os/distrobox/rocm.ini && grep -q additional_packages /usr/share/ublue-os/distrobox/rocm.ini && test -s /usr/share/octarine-os/lib/box-export.sh"
warn "gaming toolbox definition" "grep -q \"^\\[gaming\\]\" /usr/share/ublue-os/distrobox/gaming.ini"
warn "gaming toolbox isolates its home" "grep -qx ISOLATED_HOME=true /usr/share/ublue-os/distrobox/gaming.conf"
warn "dev-toolbox settings" "grep -q ^TOOLS= /usr/share/ublue-os/distrobox/dev-toolbox.conf"
warn "GDM logo override compiled" "GSETTINGS_BACKEND=memory gsettings --schemadir /usr/share/glib-2.0/schemas get org.gnome.login-screen logo | grep -qF octarine-logo.png"
warn "plymouth watermark is ours" "cmp /usr/share/plymouth/themes/octarine/watermark.png /usr/share/octarine-os/logo/octarine-logo.png"
check "initramfs holds the watermark" "lsinitrd /usr/lib/modules/*/initramfs.img | grep -qF usr/share/plymouth/themes/octarine/watermark.png"
warn "dconf profile lists the distro database" "grep -qx system-db:distro /etc/dconf/profile/user"
warn "dconf distro database holds the enabled extensions (dconf update ran over our keyfile)" "grep -aq enabled-extensions /etc/dconf/db/distro"
warn "every extension enabled by default is shipped (directory in the image), or the build recorded a missing optional package" "for u in \$(grep ^enabled-extensions= /etc/dconf/db/distro.d/90-octarine-os | grep -o \"[A-Za-z0-9._-]*@[A-Za-z0-9._-]*\"); do test -d /usr/share/gnome-shell/extensions/\$u || test -s /usr/share/octarine-os/optional-packages-missing || exit 1; done"
warn "dconf distro database holds our hot corner default" "grep -aq enable-hot-corners /etc/dconf/db/distro"
warn "dconf distro database holds our button-layout default" "grep -aq button-layout /etc/dconf/db/distro"
warn "the fastfetch default configuration parses as JSON once the full-line // comments are removed" "grep -vE '^[[:space:]]*//' /etc/xdg/fastfetch/config.jsonc | jq -e ."
for f in /usr/share/fish/vendor_conf.d/octarine-os-*.fish /usr/share/fish/vendor_functions.d/y.fish; do
	warn "fish accepts $f" "fish --no-execute $f"
done
warn "niri config parts shipped (/etc/niri)" "test -s /etc/niri/config.kdl && test -s /etc/niri/40-binds.kdl && test -s /etc/niri/50-noctalia.kdl && test -s /etc/niri/35-gestures.kdl && test -s /etc/niri/45-workspaces.kdl && test -s /etc/niri/60-window-rules.kdl"
warn "niri-setup source files shipped" "test -s /usr/share/octarine-os/niri-setup/niri-portals.conf && test -s /usr/share/octarine-os/niri-setup/10-octarine-os.toml && test -s /usr/share/octarine-os/niri-setup/keybinds/standard.kdl.in && test -s /usr/share/octarine-os/niri-setup/keybinds/compact.kdl.in && test -s /usr/share/octarine-os/niri-setup/keybinds/hhkb.kdl.in"
warn "niri accepts the shipped config when niri is installed" "! command -v niri || niri validate -c /etc/niri/config.kdl"

# ujust recipes added with switch-image, toggle-updates, update and luks-tpm-unlock (jq and skopeo are in NONCRITICAL above)
# FATAL only for the unit that stages the next image; the flatpak (a base unit) and brew timers are rows of `ujust toggle-updates`, not the OS update path
check "update unit rpm-ostreed-automatic.timer exists" "systemctl cat rpm-ostreed-automatic.timer"
for u in flatpak-system-update.timer brew-update.timer brew-upgrade.timer; do
	warn "update unit $u exists" "systemctl cat $u"
done
for u in flatpak-user-update.timer octarine-distrobox-upgrade.timer octarine-distrobox-upgrade.service; do
	warn "user update unit $u exists" "test -f /usr/lib/systemd/user/$u"
done
warn "jq and skopeo run" "jq --version && skopeo --version"
warn "staged automatic image updates are on by default (ujust toggle-updates is the user switch)" "systemctl is-enabled rpm-ostreed-automatic.timer && grep -qx AutomaticUpdatePolicy=stage /etc/rpm-ostreed.conf"
warn "mcelog is not masked and has the Intel-only drop-in" "! systemctl is-enabled mcelog.service 2>&1 | grep -qx masked && grep -q GenuineIntel /usr/lib/systemd/system/mcelog.service.d/50-octarine-intel-only.conf"
warn "automatic update retry drop-in: bounded on-failure restart" "grep -qx Restart=on-failure /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/50-octarine-retry.conf && grep -qx RestartSec=60 /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/50-octarine-retry.conf && grep -qx StartLimitBurst=5 /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/50-octarine-retry.conf"
warn "automatic update service waits for the network (base drop-in) and NetworkManager-wait-online is enabled" "grep -q After=network-online.target /usr/lib/systemd/system/rpm-ostreed-automatic.service.d/override.conf && systemctl is-enabled NetworkManager-wait-online.service"
summary=$(just --justfile /usr/share/ublue-os/justfile --summary 2>&1)
check "the assembled justfile parses (just --summary)" "just --justfile /usr/share/ublue-os/justfile --summary"
warn "the experimental second launcher runs and lists the image own recipes without a base file import" "test -x /usr/bin/ojust && /usr/bin/ojust --list | grep -q toggle-motd && /usr/bin/ojust --list | grep -q niri-setup && ! grep -E ^import /usr/share/octarine-os/justfile | grep -q -- -base.just"
has_recipe() { printf "%s\n" $summary | grep -qx -- "$1"; }
for r in switch-image toggle-updates update luks-tpm-unlock toggle-motd toggle-user-motd; do
	warn "assembled justfile lists $r" "has_recipe $r"
done
count_recipe() { printf "%s\n" $summary | grep -cx -- "$1"; }
warn "toggle-user-motd is listed exactly once (our wrapper of the base recipe)" "test \$(count_recipe toggle-user-motd) = 1"
warn "the base 00-default.just is kept as 00-default-base.just and ours imports it" "test -s /usr/share/ublue-os/just/00-default-base.just && grep -qF 00-default-base.just /usr/share/ublue-os/just/00-default.just"
warn "one motd script (executable) and the profile.d hook that calls it, interactive shells only" "test -x /usr/libexec/octarine-os/motd && grep -qF /usr/libexec/octarine-os/motd /etc/profile.d/user-motd.sh && grep -qF \"*i*)\" /etc/profile.d/user-motd.sh"
for r in toggle-nvk setup-luks-tpm-unlock remove-luks-tpm-unlock; do
	warn "assembled justfile does not list the base recipe $r" "! has_recipe $r"
done
warn "flatpak preinstall list" "test -s /usr/share/flatpak/preinstall.d/gnome.preinstall"
# FATAL identity and boot files: the image id (21-image-identity.sh asserts it too), a kernel with its initramfs (19-initramfs.sh writes it)
check "IMAGE_ID is octarine-os" "grep -qx 'IMAGE_ID=\"octarine-os\"' /usr/lib/os-release"
check "a kernel and its initramfs are in the image" "ls /usr/lib/modules/*/vmlinuz >/dev/null && ls /usr/lib/modules/*/initramfs.img >/dev/null"
echo "== result: ${warned} warning(s), $([[ ${fail} == 0 ]] && echo 'no fatal failure' || echo 'FATAL FAILURE')"
exit $fail
