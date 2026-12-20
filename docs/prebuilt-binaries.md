# Prebuilt binaries (the octarine-os-bins image)

The few programs the images carry that Fedora does not package (the sched_ext schedulers `scx_*`, the `extest` libraries for Steam Input on
Wayland, and Ghostty) are built from the `bins/` directory of this repository by `.github/workflows/bins.yml`, which publishes one small
signed image, `ghcr.io/redcodeworks/octarine-os-bins`, signed with this repository's key (`cosign.pub`).

The main image pins that image by digest (`BINS_DIGEST` in the `Containerfile`, next to the Homebrew pin) and verifies the pinned digest
with `cosign.pub` on every build; `build_files/install-binaries.sh` installs the files under `/usr`. The pin changes only through a
pull request, written by hand: after a bins build on `testing` has signed a new digest, run `just bins-bump`, review the diff and open the pull
request. The testing build of that pull request is the first image build with the new binaries.

If the binaries cannot be installed, the build fails and nothing new is published. Changes to the programs, their upstream versions and the
builder are made in `bins/`. The older `octarine-bins` image (from the former separate repository) was verified with `keys/octarine-bins.pub`,
which stays in the repository for rollbacks to older images. See the [main README](../README.md) for what the images ship.
