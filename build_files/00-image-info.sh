#!/usr/bin/bash
# Derived from ublue-os/bluefin build_files/base/00-image-info.sh (Apache-2.0, https://github.com/ublue-os/bluefin); modified for octarine-os.
# Deviation: Bluefin writes image-info.json and rewrites os-release here (PRETTY_NAME="<name> (Version: <version>)"). We keep the version in PRETTY_NAME like Bluefin (abbreviated
# to "v:<version>, k:<kernel>") but not its slot: the image identity (IMAGE_ID, IMAGE_VERSION, PRETTY_NAME) is written after dracut by
# 21-image-identity.sh, so the initramfs does not change per build. This slot only logs the base image, so the build log says what
# this build started from.

echo "::group:: ===$(basename "$0")==="

set -xeuo pipefail

echo "== base image os-release"
cat /usr/lib/os-release

echo "::endgroup::"
