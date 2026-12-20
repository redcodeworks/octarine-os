#!/usr/bin/bash
# Our own step (Bluefin has no file for it): CAP_SYS_NICE for the HOST gamescope, so it can raise its own scheduling priority (without it gamescope prints
# "No CAP_SYS_NICE, falling back to regular-priority compute and threads"). /usr is read-only on a running machine, so the file capability can only be set
# here. gamescope is an OPTIONAL package (packages/default/optional-fedora.txt): when /usr/bin/gamescope is not there, nothing happens. When it is there, a
# failed setcap or a capability that is not visible afterwards FAILS the build (the same policy as sunshine in install-binaries.sh); the capability survives the
# rest of the build, the rechunk and the update (file capabilities are xattrs, which podman, chunkah and ostree keep).
# GAMESCOPE_BIN, GAMESCOPE_SETCAP and GAMESCOPE_GETCAP replace the file and the tools (tests/image/gamescope-caps.sh).

echo "::group:: ===$(basename "$0")==="

set -euo pipefail

bin="${GAMESCOPE_BIN:-/usr/bin/gamescope}"
if [[ -e "${bin}" ]]; then
	${GAMESCOPE_SETCAP:-setcap} cap_sys_nice+ep "${bin}" || {
		echo "::error::setcap failed on ${bin}" >&2
		exit 1
	}
	caps=$(${GAMESCOPE_GETCAP:-getcap} "${bin}") || true
	[[ "${caps}" == *cap_sys_nice* ]] || {
		echo "::error::${bin} has no CAP_SYS_NICE after setcap: '${caps}'" >&2
		exit 1
	}
	echo "gamescope: ${caps}"
else
	echo "${bin} is not installed (optional package): no capability to set"
fi

echo "::endgroup::"
