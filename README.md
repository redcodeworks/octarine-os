<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="system_files/usr/share/octarine-os/logo/octarine-logo-dark-512.png"><source media="(prefers-color-scheme: light)" srcset="system_files/usr/share/octarine-os/logo/octarine-logo-light-512.png"><img src="system_files/usr/share/octarine-os/logo/octarine-logo-neutral-512.png" alt="octarineOS logo" width="560"></picture></p>

# octarineOS

A personal [bootc](https://github.com/bootc-dev/bootc) image: Fedora Silverblue on top of Universal Blue's
`silverblue-main`, with the niri compositor and Noctalia shell (installed and selectable at login next to GNOME), Cockpit, backup tools and a set of
hardening and tuning defaults. It is built daily and signed. It makes one desktop reproducible and is shared in case
parts of it are useful to you. It is one person's configuration with no promises: read what it changes before you run it.
The wider desktop setup is in [`CONFIG-GUIDE.md`](docs/CONFIG-GUIDE.md); the rest of the documentation is indexed in [`docs/README.md`](docs/README.md).

## Build status

| Image | main | testing |
|---:|---:|---:|
| default | [![default, main](https://github.com/redcodeworks/octarine-os/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/redcodeworks/octarine-os/actions/workflows/build.yml?query=branch%3Amain) | [![default, testing](https://github.com/redcodeworks/octarine-os/actions/workflows/build.yml/badge.svg?branch=testing)](https://github.com/redcodeworks/octarine-os/actions/workflows/build.yml?query=branch%3Atesting) |


## Requirements

- A PC that runs Fedora Silverblue (the current release, 45), with UEFI boot and enough disk for the image.
- An internet connection for the install and for updates.

## Highlights

From the Universal Blue base (`ghcr.io/ublue-os/silverblue-main`), not added here: distrobox, ffmpeg and the
multimedia codecs, security-key support, `ujust` and its recipes, and automatic update staging.

Added by this image:

**Desktop and apps**
- niri compositor and Noctalia shell: a second desktop session at login; `ujust niri-setup` configures it
- zsh: an alternative login shell (`ujust user-setup`)
- Backup tools: snapper, btrfs-assistant, borgbackup, restic, rclone
- Virtual disk tools: libguestfs and virt-v2v
- Virtual machines: libvirt, QEMU/KVM and virt-manager (`ujust virthost-setup` sets the host up)
- Cockpit: web-based system administration (the web service runs as a container; `sudo systemctl enable --now cockpit.service` starts it)
- PCP: performance metrics history
- Tailscale and `usbip`: VPN and USB over the network
- Podman extras: podman-compose, podman-tui, podman-docker, kind; rootless Podman socket
- gamescope, MangoHud and GameMode on the host (Steam itself is the Flatpak), steam-devices, GSConnect, GameMode config, a Proton environment snippet
- Solaar udev rules: Logitech receivers and devices work with the Solaar Flatpak
- Prebuilt sched_ext schedulers (`ujust scheduler`) and the extest libraries for Steam Input on Wayland
- Preinstalled Flatpak apps: GNOME apps, Firefox, Thunderbird, GNOME Boxes, Vorta, Flatseal, Bazaar

**Removed from the base**
- gnome-software (Bazaar is the software center)
- The Firefox RPM (the Flatpak replaces it) and `toolbox` (distrobox replaces it)

**Compilers and build tools**
- `gcc`, `g++`, `make` and the `binutils` linker: compile and link small programs

**Homebrew**
- Installed on first boot: command-line tools from Homebrew

**Distrobox**
- `ujust toolbox`: creates and manages the shipped distrobox containers (`rocm`, `gaming`)

**Hardening and defaults**
- sshd hardening: no root login, no X11 or TCP forwarding
- Kernel and network tuning: ptrace scope, restricted kernel pointers, SysRq, BBR, a higher `vm.max_map_count`, zram swap tuning
- Firewall zone with named services (Sunshine Flatpak ports, Steam streaming, GSConnect, Tailscale)
- Security-key (YubiKey) touch for sudo and polkit; 30-minute sudo timeout
- Signed images: the build verifies the base image, and updates are signature-checked after the second switch (Install, step 3)

## Install

1. Install Fedora Silverblue (the current release, 45).
2. Switch to the image (this is the first install of it), then reboot:

   ```
   sudo bootc switch ghcr.io/redcodeworks/octarine-os:latest
   ```

3. Switch again so updates are signature-verified, then reboot:

   ```
   sudo bootc switch --enforce-container-sigpolicy ghcr.io/redcodeworks/octarine-os:latest
   ```

4. Install the preinstalled apps (run it from the desktop, in a terminal):

   ```
   ujust flatpak-preinstall
   ```

5. Optionally run `ujust user-setup`, then the other recipes below.

Pin a dated build, try the unreleased one, or roll back:

```
sudo bootc switch --enforce-container-sigpolicy ghcr.io/redcodeworks/octarine-os:latest-<date>-<sha>   # pin (tags are on the package page)
sudo bootc switch --enforce-container-sigpolicy ghcr.io/redcodeworks/octarine-os:testing               # unreleased build
sudo bootc rollback                                                                                    # boot the previous deployment
```

## Recipes

Run `ujust --list` for all of them; each recipe explains itself (`--help`).

In a terminal, some status lines (errors, warnings, successes, things you must do) start with an emoji. Set `NO_EMOJI` to any non-empty value, or `OCTARINE_PLAIN=1`, to turn them off; piped or redirected output never has them.

| Recipe | What it does |
|---|---|
| `ujust flatpak-preinstall` | Installs the Flatpak apps the image lists, from Flathub only (it tells you the one `sudo` command if a Fedora remote must be turned off first) |
| `ujust user-setup` | Checklist for a new user: groups, login shell (zsh is opt-in), Flatpak access, fonts, a fish terminal profile, GNOME search providers |
| `ujust gaming-setup` | Checklist for gaming: Steam (Flatpak), ProtonUp-Qt, Lutris, gamescope, MangoHud, Proton-GE, extest, launchers and GameMode tuning |
| `ujust niri-setup` | The niri session itself ships in the image; this writes the niri config, the portal file and the Noctalia polkit agent into your home directory |
| `ujust toolbox [<name>]` | Lists, creates and manages distrobox containers |
| `ujust switch-image [channel]` | Switches to another channel (latest, testing); `--list` shows what is published |
| `ujust toggle-updates [enable\|disable\|status]` | Checklist of the automatic updates: image, Flatpak, distrobox and Homebrew |
| `ujust update` | Updates exactly the sources that `ujust toggle-updates` has switched on |
| `ujust toggle-motd` | Turns the message of the day (a fastfetch summary, or a tip when fastfetch is not installed) on or off for every shell; `toggle-user-motd` is the same switch |
| `ujust luks-tpm-unlock [enroll\|remove]` | Checklist of the LUKS devices: enrolls or removes TPM2 auto-unlock |
| `ujust hardware-setup [--list]` | Checklist of vendor and hardware specific setup; every step is hidden when your machine lacks that hardware (AMD GPU, ROCm in a container, Secure Boot, TPM unlock, security key, fan sensors, Wake-on-LAN, IOMMU for passthrough) |
| `ujust scheduler [--boot NAME\|none] [--gamemode skip\|none\|NAME] [--restore] [--status]` | Choose a sched_ext CPU scheduler at boot and, separately, for the time GameMode is active; everything is off until you choose |
| `ujust wake-on-lan [--status\|--off]` | Turn on Wake-on-LAN for the wired network card through NetworkManager (the BIOS or UEFI setting is yours) |
| `ujust windows-dualboot [--apply\|--remove]` | Adds a Windows entry to the GRUB menu when Windows is on a second disk with its own boot partition; shows what it would do first, `--apply` writes it |
| `ujust sensors-setup [--yes\|--no]` | Detects the fan and temperature chip of your board and loads its driver at boot, so the fan headers show up in `sensors` |
| `ujust gnome-candy <recipe>` | Themes and icons from [candy-for-gnome](https://github.com/redcodeworks/candy-for-gnome), installed into your home directory |
| `ujust virthost-setup` | Turn the machine into a KVM/libvirt host: check the CPU, verify the libvirt daemons, optional IOMMU kernel arguments for device passthrough, libvirt group and default connection, VM image directory, virtio driver ISO, a LAN bridge |

## Contributing

This is a personal image; see `AGENTS.md`. Fork it rather than sending changes here.

## License

Apache-2.0, inherited from the [Universal Blue image template](https://github.com/ublue-os/image-template).
See `LICENSE`.

## Credits

The logo is a recolored version of the Fedora Silverblue logo; Fedora and the Fedora logo are trademarks of Red Hat, Inc.
The wordmark is set in JetBrains Mono (SIL OFL 1.1, © The JetBrains Mono Project Authors).

The shipped niri key bindings and defaults follow niri's own default configuration (GPL-3.0-or-later, by the niri authors).

The image ships prebuilt [extest](https://github.com/Supreeeme/extest) libraries (by Supreeeme and contributors, MIT license, built
from the owner's fork) that `ujust gaming-setup` installs for Steam, and the [sched_ext schedulers](https://github.com/sched-ext/scx)
(scx, GPL-2.0, by the sched-ext authors); the license texts and source records are in `/usr/share/licenses/octarine-binaries/`. They are built in the owner's separate octarine-bins repository; if they cannot be installed the build fails (nothing new is published, the previous image stays).


The Cockpit web service units are derived from [ucore](https://github.com/ublue-os/ucore) (Universal Blue, Apache-2.0).

The numbered build scripts are derived from Bluefin's [build_files/base](https://github.com/ublue-os/bluefin/tree/main/build_files/base) (Universal Blue, Apache-2.0).

This image builds on [Universal Blue](https://universal-blue.org)'s `silverblue-main` base, its Homebrew files image and its image template (the template is Apache-2.0). The firewall service definition for GSConnect is from the GSConnect developers (GPL-2.0-or-later, noted in the file).

## About this repo

This is a personal project, assisted by Claude (Anthropic's coding assistant), so please excuse the slop.
I have only tested it on my own machine and will not actively maintain it beyond my own needs.

### Fork it

If you find something valuable here, you are encouraged to fork it: change the image name and organization,
generate your own signing key, and adjust the package lists (plain text files under `packages/`, one per image kind) and the files under `system_files/` to your taste. The
steps are in `CLAUDE.md`.
