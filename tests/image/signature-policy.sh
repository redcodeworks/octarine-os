#!/usr/bin/env bash
# build_files/01-signature-policy.sh runs only inside the image build, so this test runs it against a temp directory (SIGPOLICY_ROOT, SIGPOLICY_COSIGN_PUB) with a
# minimal fake policy.json and checks what it writes. Needs: bash, python3. Run: tests/image/signature-policy.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
pass=0
failn=0
t() { if bash -c "$2"; then pass=$((pass + 1)); echo "ok   $1"; else failn=$((failn + 1)); echo "FAIL $1"; fi; }

mkdir -p "$root/etc/containers"
echo "fake-key" >"$root/cosign.pub"
cat >"$root/etc/containers/policy.json" <<'JSON'
{"default": [{"type": "reject"}], "transports": {"docker": {"example.org/x": [{"type": "insecureAcceptAnything"}], "": [{"type": "insecureAcceptAnything"}]}}}
JSON

out=$(SIGPOLICY_ROOT="$root" SIGPOLICY_COSIGN_PUB="$root/cosign.pub" IMAGE_ORG=MyOrg IMAGE_NAME=My-Image bash "$here/build_files/01-signature-policy.sh" 2>&1)
rc=$?
t "the script exits 0" "[ $rc = 0 ] || { echo '$out' | tail -5; exit 1; }"
pol="$root/etc/containers/policy.json"
t "the entry for the (lowercased) reference is sigstoreSigned with the real keyPath and matchRepository" "python3 -I - '$pol' <<'PY'
import json, sys
e = json.load(open(sys.argv[1]))['transports']['docker']['ghcr.io/myorg/my-image']
assert e == [{'type': 'sigstoreSigned', 'keyPath': '/etc/pki/containers/myorg-my-image.pub', 'signedIdentity': {'type': 'matchRepository'}}], e
PY"
t "the catch-all scope stays and comes last, the other scope is kept" "python3 -I - '$pol' <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))['transports']['docker']
assert list(d)[-1] == '' and 'example.org/x' in d, list(d)
PY"
t "the key is installed under the prefix" "[ \"\$(cat '$root/etc/pki/containers/myorg-my-image.pub')\" = fake-key ]"
t "registries.d turns on the sigstore attachments" "grep -q 'use-sigstore-attachments: true' '$root/etc/containers/registries.d/myorg-my-image.yaml'"
t "a missing key source writes nothing and exits 0" "SIGPOLICY_ROOT='$root/none' SIGPOLICY_COSIGN_PUB='$root/missing' IMAGE_ORG=a IMAGE_NAME=b bash '$here/build_files/01-signature-policy.sh' >/dev/null 2>&1 && [ ! -e '$root/none' ]"
echo
echo "$pass passed, $failn failed"
[ "$failn" = 0 ]
