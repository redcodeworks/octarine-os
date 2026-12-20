# Vendored public keys

`ublue-os-brew-cosign.pub` is the cosign public key of `ghcr.io/ublue-os/brew` (Universal Blue's
files-only Homebrew image), copied from https://github.com/ublue-os/brew/blob/main/cosign.pub
(2026-11-08, long-lived key). CI resolves `ghcr.io/ublue-os/brew:latest` to a digest at the start of each run and verifies that digest against it before the
build (`upstream_pin.py`). Not this image's own signing key (that is `cosign.pub` in the repo root). If upstream rotates
its key, verification fails: re-read the file from the URL above and compare before replacing it.

`ublue-os-main-cosign.pub` is the cosign public key of Universal Blue's `main` repository, read from
https://github.com/ublue-os/main/blob/main/cosign.pub (2026-11-09; the akmods repository carries the same key). CI verifies the signature of the
base image (`silverblue-main`) against it before building on it (`base_pin.py`).

`octarine-bins.pub` is the cosign public key of the octarine-bins repository's image; CI verifies the digest of `ghcr.io/redcodeworks/octarine-bins:latest` against it at the start of each run (`upstream_pin.py`).

Secure Boot of the kernel (no file here): `.github/scripts/40-report/secureboot_check.py` is Bluefin's and Aurora's `secureboot` recipe. It copies `vmlinuz` out of the built image and runs
`sbverify --cert` with Universal Blue's kernel signing key, downloaded on every run from
https://github.com/ublue-os/akmods/raw/main/certs/public_key.der (DER, converted to PEM; subject `O=Universal Blue, OU=kernel signing, CN=ublue kernel`, valid until 2124,
SHA-256 fingerprint `4E:5C:68:47:4C:B1:33:FD:89:84:D9:59:97:62:CE:CE:91:00:C3:E6:CD:8A:97:09:AE:AA:BD:85:DD:9E:70:D1`). On 2026-11-14 this file was byte-identical to
`/etc/pki/akmods/certs/akmods-ublue.der` of the built image. TRUST: the key is read live from the `main` branch of a third-party repository, so whoever controls that branch
decides what passes; it is not pinned here on purpose (a pin would break at the first key rotation, and the check exists to prove the kernel matches what Universal Blue publishes).
The Fedora signature (`kernel-signer`, Fedora Secure Boot CA) is printed by `sbverify --list` but never checked. The check proves the kernel boots on machines with the Universal Blue
MOK enrolled, not on a stock Secure Boot machine.
