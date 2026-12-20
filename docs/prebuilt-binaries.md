# Prebuilt binaries (the octarine-bins image)

The few programs the images carry that Fedora does not package (the sched_ext schedulers `scx_*`, the `extest` libraries for Steam Input on
Wayland, Ghostty, and the Sunshine game-streaming host once octarine-bins publishes it) are built in the separate repository `redcodeworks/octarine-bins`, which publishes one small signed image,
`ghcr.io/redcodeworks/octarine-bins`, with its own signing key.

This repository uses the floating `latest` tag of that image (the octarine-bins repository moves it only when it promotes a tested image). Each
CI run resolves `latest` to a digest once, verifies it with `keys/octarine-bins.pub` (it fails closed) and builds from that digest, which the
image records in the label `org.octarineos.upstream-bins`; `build_files/install-binaries.sh` installs the files under `/usr`. There is no pin
to bump: a newly promoted binaries image reaches the next build (the next push to `testing` or `main`, or the next scheduled run, which does
not skip when the digest moved).

If a program this image knows (scx, extest, Ghostty) is missing or cannot be installed, the build fails and nothing new is published. A new program that octarine-bins publishes but this image does not know yet is skipped, not installed: the build log and the smoke test warn about it and the name is listed in `/usr/share/octarine-os/binaries-skipped`. It is installed once the installer learns it. Changes to the programs, their upstream versions and the
builder happen in the octarine-bins repository. See the [main README](../README.md) for what the images ship.

## Sunshine

Sunshine (GPL-3.0) is the game-streaming host for Moonlight. When the binaries image carries it, the installer places its files under `/usr`
(program, systemd user unit, udev rules, a module-load file for `uhid`, desktop entries, web UI) and gives the program the file capabilities it
needs for screen capture (`cap_sys_admin`, `cap_sys_nice`). Sunshine is not required yet: an older binaries image without it builds as before.

Nothing starts by itself. After booting an image that has it:

- Start it for your session: `systemctl --user enable --now app-dev.lizardbyte.app.Sunshine.service` (the web UI is on port 47990).
- Open the firewall for it (the service definition `sunshine` ships, and the default zone names it): `sudo firewall-cmd --add-service=sunshine --permanent`
  only if you use another zone.
- Check hardware encoding: `vainfo` should list H.264 and HEVC with `VAEntrypointEncSlice`.
- If virtual input is refused, check that you are in the `input` group.
