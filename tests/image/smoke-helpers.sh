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
t "warn of a true command prints PASS and no annotation" "out=\$(. $root/helpers.sh; warn d true; echo \"warned=\$warned\") && grep -q '^PASS d' <<<\"\$out\" && ! grep -q '::warning' <<<\"\$out\" && grep -q 'warned=0' <<<\"\$out\""
t "warn appends a line to GITHUB_STEP_SUMMARY when it is set" "GITHUB_STEP_SUMMARY=$root/sum; export GITHUB_STEP_SUMMARY; (. $root/helpers.sh; warn 'in summary' false) >/dev/null; grep -q 'in summary' $root/sum"
t "warn works without GITHUB_STEP_SUMMARY (unset)" "unset GITHUB_STEP_SUMMARY; (. $root/helpers.sh; set -u; warn d false) >/dev/null"
t "a failing warn and a passing check leave the exit state ok, a later failing check still fails" "[ \"\$(. $root/helpers.sh; warn a false >/dev/null; check b true >/dev/null; check c false >/dev/null; warn d false >/dev/null; echo \$fail)\" = 1 ]"
echo
echo "$pass passed, $failn failed"
[ "$failn" = 0 ]
