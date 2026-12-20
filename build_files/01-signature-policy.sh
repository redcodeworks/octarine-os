#!/usr/bin/bash
# Our own step (Bluefin has no file for it): the container signature policy for this image and its sibling repositories.

echo "::group:: ===$(basename "$0")==="

set -eoux pipefail

# Needs IMAGE_ORG and IMAGE_NAME (Containerfile build args) and cosign.pub from the repo root.
# Everything is derived from them, so a fork only changes config/image.env and cosign.pub. The rule is for this one repository; it is what
# makes `bootc switch --enforce-container-sigpolicy` and the updates of a machine on this image check the signature. (Until 2026-12-20 the
# policy also named the dx, gx, NVIDIA and dx-gx repositories so a machine could switch between the variants; those images no longer exist
# and a machine on an old image keeps its own policy.)
# SIGPOLICY_ROOT (empty in the build) prefixes the /etc paths written here and SIGPOLICY_COSIGN_PUB names the key source: tests/image/signature-policy.sh
# runs this script against a temp directory. The keyPath INSIDE the policy stays the real /etc/pki/containers path.
root="${SIGPOLICY_ROOT:-}"
cosign_pub="${SIGPOLICY_COSIGN_PUB:-/ctx/cosign.pub}"
if [[ -n "${IMAGE_ORG:-}" && -n "${IMAGE_NAME:-}" && -f "${cosign_pub}" ]]; then
	org="${IMAGE_ORG,,}"
	name="${IMAGE_NAME,,}"
	ref="ghcr.io/${org}/${name}"
	key="/etc/pki/containers/${org}-${name}.pub"
	install -Dm644 "${cosign_pub}" "${root}${key}"
	mkdir -p "${root}/etc/containers/registries.d"
	printf 'docker:\n  ghcr.io/%s:\n    use-sigstore-attachments: true\n' "${org}" \
		>"${root}/etc/containers/registries.d/${org}-${name}.yaml"
	python3 - "${key}" "${ref}" "${root}/etc/containers/policy.json" <<'PY'
import json
import sys

key, ref, path = sys.argv[1], sys.argv[2], sys.argv[3]
policy = json.load(open(path))
scopes = policy["transports"]["docker"]
catch_all = scopes.pop("", None)
scopes[ref] = [{"type": "sigstoreSigned", "keyPath": key, "signedIdentity": {"type": "matchRepository"}}]
if catch_all is not None:
    scopes[""] = catch_all
with open(path, "w") as f:
    json.dump(policy, f, indent=4)
    f.write("\n")
PY
else
	echo "IMAGE_ORG, IMAGE_NAME or cosign.pub missing: not adding a signature policy for this image"
fi

echo "::endgroup::"
