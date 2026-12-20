# Prebuilt binaries (the octarine-bins image)

The few programs the images carry that Fedora does not package (the sched_ext schedulers `scx_*`, the `extest` libraries for Steam Input on
Wayland and Ghostty) are built in the separate repository `redcodeworks/octarine-bins`, which publishes one small signed image,
`ghcr.io/redcodeworks/octarine-bins`, with its own signing key.

This repository uses the floating `latest` tag of that image (the octarine-bins repository moves it only when it promotes a tested image). Each
CI run resolves `latest` to a digest once, verifies it with `keys/octarine-bins.pub` (it fails closed) and builds from that digest, which the
image records in the label `org.octarineos.upstream-bins`; `build_files/install-binaries.sh` installs the files under `/usr`. There is no pin
to bump: a newly promoted binaries image reaches the next build (the next push to `testing` or `main`, or the next scheduled run, which does
not skip when the digest moved).

If a program this image knows (scx, extest, Ghostty) is missing or cannot be installed, the build fails and nothing new is published. A new program that octarine-bins publishes but this image does not know yet is skipped, not installed: the build log and the smoke test warn about it and the name is listed in `/usr/share/octarine-os/binaries-skipped`. It is installed once the installer learns it. Changes to the programs, their upstream versions and the
builder happen in the octarine-bins repository. See the [main README](../README.md) for what the images ship.

## Sunshine

The image does not install Sunshine. Run the Flathub Flatpak (`dev.lizardbyte.app.Sunshine`) as your own install. What the image provides for it: the firewalld service `sunshine` (ports 47984, 47989, 47990, 48010 TCP and 47998 to 48000 UDP, named by the default zone), and `/usr/lib/udev/rules.d/60-octarine-streaming-input.rules` plus `/usr/lib/modules-load.d/60-octarine-streaming-input.conf` (access to `uinput` and `uhid`, the `uhid` module, and the virtual gamepads, keyboards and mice). If octarine-bins still publishes a `sunshine` component, the installer skips it on purpose.
