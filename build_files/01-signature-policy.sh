#!/usr/bin/bash
# Our own step (Bluefin has no file for it): the container signature policy for this image and its sibling repositories.

echo "::group:: ===$(basename "$0")==="

set -eoux pipefail

# Needs IMAGE_ORG and IMAGE_NAME (Containerfile build args) and cosign.pub from the repo root.
# Everything is derived from them, so a fork only changes config/image.env and cosign.pub. The rule is for this one repository; it is what
# makes `bootc switch --enforce-container-sigpolicy` and the updates of a machine on this image check the signature. (Until 2026-12-20 the
# policy also named the dx, gx, NVIDIA and dx-gx repositories so a machine could switch between the variants; those images no longer exist
# and a machine on an old image keeps its own policy.)
if [[ -n "${IMAGE_ORG:-}" && -n "${IMAGE_NAME:-}" && -f /ctx/cosign.pub ]]; then
	org="${IMAGE_ORG,,}"
	name="${IMAGE_NAME,,}"
	refs="ghcr.io/${org}/${name}"
	key="/etc/pki/containers/${org}-${name}.pub"
	install -Dm644 /ctx/cosign.pub "${key}"
	printf 'docker:\n  ghcr.io/%s:\n    use-sigstore-attachments: true\n' "${org}" \
		>"/etc/containers/registries.d/${org}-${name}.yaml"
	python3 - "${key}" ${refs} <<'PY'
import json
import sys

key, refs = sys.argv[1], sys.argv[2:]
path = "/etc/containers/policy.json"
policy = json.load(open(path))
scopes = policy["transports"]["docker"]
catch_all = scopes.pop("", None)
for ref in refs:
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
