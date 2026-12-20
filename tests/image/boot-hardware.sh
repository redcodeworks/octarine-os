#!/usr/bin/env bash
# Layer files for boot and hardware, tested without an image: the bootc kargs.d file parses and holds the two kernel arguments, the WirePlumber drop-in has balanced
# brackets and quotes and the Scarlett values, and sshd accepts the hardening file and reports key-pair-only logins (sshd -t / -T against a throwaway host key made in a
# temp dir; needs no root). Needs: bash, python3 (tomllib), ssh-keygen, sshd. Run: tests/image/boot-hardware.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failn=0
t() { if bash -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; failn=$((failn + 1)); fi; }
kargs="$here/system_files/usr/lib/bootc/kargs.d/20-octarine-os.toml"
t "kargs.d parses as TOML with exactly the two arguments" "python3 -I - '$kargs' <<'PY'
import sys, tomllib
d = tomllib.load(open(sys.argv[1], 'rb'))
assert d == {'kargs': ['iommu=pt', 'amdgpu.ppfeaturemask=0xfff7ffff']}, d
PY"
wp="$here/system_files/usr/share/wireplumber/wireplumber.conf.d/51-scarlett-buffer.conf"
t "the WirePlumber drop-in has balanced brackets, braces and quotes and the buffer values" "python3 -I - '$wp' <<'PY'
import sys
t = ''.join(l for l in open(sys.argv[1]) if not l.lstrip().startswith('#'))
assert t.count('[') == t.count(']') and t.count('{') == t.count('}') and t.count('\"') % 2 == 0
assert 'api.alsa.period-size = 2048' in t and 'api.alsa.headroom = 512' in t and t.count('Focusrite_Scarlett') == 2
PY"
if command -v sshd >/dev/null && command -v ssh-keygen >/dev/null; then
	ssh-keygen -q -t ed25519 -N '' -f "$root/hostkey" >/dev/null
	printf 'HostKey %s\nInclude %s\n' "$root/hostkey" "$here/system_files/etc/ssh/sshd_config.d/45-hardening.conf" >"$root/sshd_config"
	t "sshd -t accepts the config with the hardening file" "sshd -t -f '$root/sshd_config'"
	sshd -T -f "$root/sshd_config" -C user=test,host=localhost,addr=127.0.0.1 >"$root/effective" 2>&1 # newer OpenSSH prints the keywords capitalized: compare ignoring case
	for want in "passwordauthentication no" "kbdinteractiveauthentication no" "pubkeyauthentication yes" "authenticationmethods publickey" "permitrootlogin no"; do
		t "sshd -T reports: $want" "grep -qix '$want' '$root/effective'"
	done
else
	echo "FAIL sshd or ssh-keygen is not installed (needs openssh-server)"
	failn=$((failn + 1))
fi
[ "$failn" = 0 ]
