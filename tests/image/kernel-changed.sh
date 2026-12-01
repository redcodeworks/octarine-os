#!/usr/bin/env bash
# Tests for kernel-changed (the kernel gate of the automatic update): exit 0 when the registry's kernel differs, 1 when it is the same
# as the booted or the staged deployment's, 255 when it cannot be read. Fake `rpm-ostree` and `skopeo`.
# Needs: bash, jq.
# Run: tests/image/kernel-changed.sh
set -uo pipefail

here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "${root:?}"' EXIT
script="$here/system_files/usr/libexec/octarine-os/kernel-changed"
pass=0
failn=0

mkdir "$root/bin"
# rpm-ostree status --json: the deployments in $DEPLOYMENTS (a JSON array); skopeo inspect: $REMOTE_KERNEL as the label, or fails when unset
cat >"$root/bin/rpm-ostree" <<'FAKE'
#!/usr/bin/env bash
[[ "$1 $2" == "status --json" && -n "${DEPLOYMENTS:-}" ]] || exit 1
echo "{\"deployments\": ${DEPLOYMENTS}}"
FAKE
cat >"$root/bin/skopeo" <<'FAKE'
#!/usr/bin/env bash
[[ "$1" == inspect && "$2" == docker://ghcr.io/example/img:latest && -n "${REMOTE_KERNEL:-}" ]] || exit 1
echo "{\"Labels\": {\"ostree.linux\": \"${REMOTE_KERNEL}\"}}"
FAKE
chmod +x "$root/bin/rpm-ostree" "$root/bin/skopeo"

# deployment <kernel>: one deployment as `rpm-ostree status --json` prints it (the kernel sits in the stored manifest annotations)
deployment() {
	jq -cn --arg k "$1" '{"container-image-reference": "ostree-image-signed:docker://ghcr.io/example/img:latest",
		"base-commit-meta": {"ostree.manifest": ({"annotations": {"ostree.linux": $k}} | tojson)}}'
}

# run <name> <expected exit code> <deployments JSON> <remote kernel>
run() {
	DEPLOYMENTS="$3" REMOTE_KERNEL="$4" PATH="$root/bin:$PATH" bash "$script" >"$root/out" 2>&1
	local rc=$?
	if [[ $rc == "$2" ]]; then
		pass=$((pass + 1))
		echo "ok   $1"
	else
		failn=$((failn + 1))
		echo "FAIL $1 (rc=$rc, expected $2)"
		sed 's/^/     /' "$root/out"
	fi
}

booted=$(deployment 7.3.6)
staged=$(deployment 7.3.7)
run "same kernel as the booted deployment: skip" 1 "[$booted]" 7.3.6
run "newer kernel in the registry: run" 0 "[$booted]" 7.3.7
run "the staged deployment already has the registry's kernel: skip" 1 "[$staged,$booted]" 7.3.7
run "the registry moved on past the staged kernel: run" 0 "[$staged,$booted]" 7.3.8
run "registry unreadable: failure" 255 "[$booted]" ""
run "no deployment information: failure" 255 "" 7.3.6
run "deployment without a kernel annotation: failure" 255 '[{"container-image-reference": "ostree-image-signed:docker://ghcr.io/example/img:latest"}]' 7.3.6

echo "$pass passed, $failn failed"
[[ $failn == 0 ]]
