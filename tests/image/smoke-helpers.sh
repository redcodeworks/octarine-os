#!/usr/bin/env bash
# Behavior of the two helpers of .github/scripts/60-smoke/default-smoke.sh: `check` (fatal) and `warn` (never fatal). Only the helper block between the
# "helpers begin" and "helpers end" marker lines is sourced, so no image is needed. Run: tests/image/smoke-helpers.sh. Needs: bash, sed.
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
pass=0
failn=0
ok() {
	pass=$((pass + 1))
	echo "ok   $1"
}
bad() {
	failn=$((failn + 1))
	echo "FAIL $1"
}
t() { if bash -c "$2"; then ok "$1"; else bad "$1"; fi; } # description, a bash snippet that must exit 0

sed -n '/^# --- helpers begin$/,/^# --- helpers end$/p' "$here/.github/scripts/60-smoke/default-smoke.sh" >"$root/helpers.sh"
[ -s "$root/helpers.sh" ] || {
	echo "FAIL the helper block markers are missing in default-smoke.sh"
	exit 1
}

t "check passes and keeps fail=0 for a true command" "[ \"\$(. $root/helpers.sh; check d true >/dev/null; echo \$fail)\" = 0 ]"
t "check sets fail=1 for a false command" "[ \"\$(. $root/helpers.sh; check d false >/dev/null; echo \$fail)\" = 1 ]"
t "warn never sets fail, counts the warning and prints WARN" "out=\$(. $root/helpers.sh; warn d false; echo \"fail=\$fail warned=\$warned\") && grep -q '^WARN d' <<<\"\$out\" && grep -q 'fail=0 warned=1' <<<\"\$out\""
t "warn prints a GitHub warning annotation" "(. $root/helpers.sh; warn 'some text' false) | grep -q '^::warning.*some text'"
t "warn of a true command collects a PASS line (printed by pass_group in a log group) and prints no annotation" "out=\$(. $root/helpers.sh; warn d true; pass_group; echo \"warned=\$warned\") && grep -q '^PASS d' <<<\"\$out\" && grep -q '^::group::1 check' <<<\"\$out\" && grep -q '^::endgroup::' <<<\"\$out\" && ! grep -q '::warning' <<<\"\$out\" && grep -q 'warned=0' <<<\"\$out\""
t "a failing command's output is printed under the FAIL and WARN lines" "out=\$(. $root/helpers.sh; check c1 'echo the-cause >&2; false'; warn w1 'echo other-cause; false') && grep -q '^FAIL c1' <<<\"\$out\" && grep -q '| the-cause' <<<\"\$out\" && grep -q '^WARN w1' <<<\"\$out\" && grep -q '| other-cause' <<<\"\$out\""
t "check prints a fatal annotation, a passing check prints no PASS line before pass_group" "out=\$(. $root/helpers.sh; check c1 false; check c2 true) && grep -q '^::error title=Smoke FATAL::c1' <<<\"\$out\" && ! grep -q 'PASS c2' <<<\"\$out\""
t "warn appends a line to GITHUB_STEP_SUMMARY when it is set" "GITHUB_STEP_SUMMARY=$root/sum; export GITHUB_STEP_SUMMARY; (. $root/helpers.sh; warn 'in summary' false) >/dev/null; grep -q 'in summary' $root/sum"
t "warn works without GITHUB_STEP_SUMMARY (unset)" "unset GITHUB_STEP_SUMMARY; (. $root/helpers.sh; set -u; warn d false) >/dev/null"
t "a failing warn and a passing check leave the exit state ok, a later failing check still fails" "[ \"\$(. $root/helpers.sh; warn a false >/dev/null; check b true >/dev/null; check c false >/dev/null; warn d false >/dev/null; echo \$fail)\" = 1 ]"

# policy_covers_image: a sigstoreSigned entry for the reference, its key file present, and the registries.d file with the attachments switched on
mkpol() { # dir [skip-key] [skip-reg] [type]
	local d=$1 t=${4:-sigstoreSigned}
	mkdir -p "$d/etc/containers/registries.d" "$d/etc/pki/containers"
	printf '{"transports":{"docker":{"ghcr.io/org/img":[{"type":"%s","keyPath":"/etc/pki/containers/org-img.pub"}],"":[{"type":"insecureAcceptAnything"}]}}}\n' "$t" >"$d/etc/containers/policy.json"
	[ -n "${2:-}" ] || echo key >"$d/etc/pki/containers/org-img.pub"
	[ -n "${3:-}" ] || printf 'docker:\n  ghcr.io/org:\n    use-sigstore-attachments: true\n' >"$d/etc/containers/registries.d/org-img.yaml"
}
mkpol "$root/p1"
mkpol "$root/p2" 1
mkpol "$root/p3" "" 1
mkpol "$root/p4" "" "" insecureAcceptAnything
mkpol "$root/p5"
sed -i 's/true/false/' "$root/p5/etc/containers/registries.d/org-img.yaml"
pol() { echo "REF=${3:-ghcr.io/org/img} SMOKE_ROOT=$root/$1; export REF SMOKE_ROOT; . $root/helpers.sh; policy_covers_image"; }
t "policy_covers_image passes for a complete policy (also for a mixed-case reference)" "bash -c '$(pol p1)' && bash -c '$(pol p1 x GHCR.io/Org/Img)'"
t "policy_covers_image fails when the key file is missing" "! bash -c '$(pol p2)'"
t "policy_covers_image fails when the registries.d file is missing" "! bash -c '$(pol p3)'"
t "policy_covers_image fails when the entry is not sigstoreSigned" "! bash -c '$(pol p4)'"
t "policy_covers_image fails when the attachments are not switched on" "! bash -c '$(pol p5)'"
t "policy_covers_image fails for a reference the policy does not name" "! bash -c '$(pol p1 x ghcr.io/org/other)'"
echo
echo "$pass passed, $failn failed"
[ "$failn" = 0 ]
