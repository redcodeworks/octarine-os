#!/usr/bin/env bash
# Tests for keep-deployments (the newest three of the latest kernel, the newest one of each of the two kernels before it): which deployments get pinned or unpinned for a given
# `rpm-ostree status --json`, with fake `rpm-ostree` and `ostree`.
# Needs: bash, jq.
# Run: tests/image/keep-deployments.sh
set -uo pipefail

here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "${root:?}"' EXIT
script="$here/system_files/usr/libexec/octarine-os/keep-deployments"
pass=0
failn=0

# fakes: `rpm-ostree status --json` prints the fixture, `ostree admin pin ...` logs its arguments
mkdir "$root/bin"
cat >"$root/bin/rpm-ostree" <<'FAKE'
#!/usr/bin/env bash
[[ "$*" == "status --json" ]] && cat "$FIXTURE"
FAKE
cat >"$root/bin/ostree" <<'FAKE'
#!/usr/bin/env bash
[[ "$1 $2" == "admin pin" ]] || exit 1
shift 2 && { [[ "$1" == --unpin ]] && echo "unpin $2" || echo "pin $1"; } >>"$CALLS"
FAKE
chmod +x "$root/bin/rpm-ostree" "$root/bin/ostree"

# entry <booted:0|1> <pinned:0|1> <kernel|-> : one deployment as a JSON object ("-" = no manifest annotation)
entry() {
	local booted=true pinned=true manifest
	[[ $1 == 1 ]] || booted=false
	[[ $2 == 1 ]] || pinned=false
	if [[ $3 == - ]]; then
		manifest='{}'
	else
		manifest=$(jq -nc --arg k "$3" '{annotations: {"ostree.linux": $k}}')
	fi
	jq -nc --argjson b "$booted" --argjson p "$pinned" --arg m "$manifest" \
		'{booted: $b, pinned: $p, "base-commit-meta": {"ostree.manifest": $m}}'
}

# run <name> <expected calls, one per line> <LATEST_KEEP> <OLDER_KERNELS>: the deployments, newest first, come on stdin, one JSON object per line
run() {
	rm -f "$root/calls"
	touch "$root/calls"
	jq -s '{deployments: .}' >"$root/fixture"
	FIXTURE="$root/fixture" CALLS="$root/calls" LATEST_KEEP="${3:-3}" OLDER_KERNELS="${4:-2}" PATH="$root/bin:$PATH" bash "$script" >"$root/out" 2>&1
	local rc=$?
	if [[ $rc == 0 && "$(cat "$root/calls")" == "$2" ]]; then
		pass=$((pass + 1))
		echo "ok   $1"
	else
		failn=$((failn + 1))
		echo "FAIL $1 (rc=$rc), calls:"
		sed 's/^/     /' "$root/calls"
	fi
}

run "three on the newest kernel are kept, a fourth is unpinned" "unpin 3" < <(
	entry 1 1 k2
	entry 0 1 k2
	entry 0 1 k2
	entry 0 1 k2
)
run "two older kernels keep one each, a third older kernel is unpinned" "unpin 3" < <(
	entry 1 1 k3
	entry 0 1 k2
	entry 0 1 k1
	entry 0 1 k0
)
run "two on an older kernel: the older of them is unpinned" "unpin 3" < <(
	entry 1 1 k2
	entry 0 1 k2
	entry 0 1 k1
	entry 0 1 k1
)
run "fewer deployments than the limits change nothing" "" < <(
	entry 1 1 k2
	entry 0 1 k1
)
run "the five-entry total" $'unpin 3\nunpin 6\nunpin 7\nunpin 8\nunpin 9' < <(
	entry 1 1 k5
	entry 0 1 k5
	entry 0 1 k5
	entry 0 1 k5
	entry 0 1 k4
	entry 0 1 k3
	entry 0 1 k3
	entry 0 1 k2
	entry 0 1 k1
	entry 0 1 k0
)
run "a staged deployment is index 0 and counts as the latest kernel" "unpin 4" < <(
	entry 0 0 k2
	entry 1 1 k1
	entry 0 1 k2
	entry 0 1 k2
	entry 0 1 k2
)
run "the booted one with a covered kernel stays pinned, the one after it goes" "unpin 4" < <(
	entry 0 1 k2
	entry 0 1 k2
	entry 0 1 k2
	entry 1 1 k2
	entry 0 1 k2
)
run "the booted one gets pinned when it is not" "pin 1" < <(
	entry 0 1 k2
	entry 1 0 k1
)
run "the booted one beyond the older kernels stays, its sibling goes" $'unpin 4' < <(
	entry 0 1 k3
	entry 0 1 k2
	entry 0 1 k1
	entry 1 1 k0
	entry 0 1 k0
)
run "a deployment without annotation is kept and uses no slot" "" < <(
	entry 1 1 k2
	entry 0 1 -
	entry 0 1 -
	entry 0 1 k1
	entry 0 1 k0
)
run "a hand pin is released like any other (covered kernel)" "unpin 2" < <(
	entry 1 1 k2
	entry 0 1 k1
	entry 0 1 k1
)
run "unpinned entries past the limits change nothing" "" < <(
	entry 1 1 k2
	entry 0 0 k2
	entry 0 0 k1
)
run "the limits come from LATEST_KEEP and OLDER_KERNELS" "unpin 2" 1 1 < <(
	entry 1 1 k3
	entry 0 1 k2
	entry 0 1 k1
)

echo "passed: $pass, failed: $failn"
[[ "$failn" == 0 ]]
