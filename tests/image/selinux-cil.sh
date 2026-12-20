#!/usr/bin/env bash
# The local SELinux module source is plain text that only the image build compiles (semodule -i). Cheap checks: balanced parentheses and the eight snapperd_data_t
# filecon rules for the .snapshots paths. Needs: bash, python3. Run: tests/image/selinux-cil.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
f="$here/system_files/usr/share/octarine-os/selinux/octarine-local.cil"
failn=0
t() { if bash -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; failn=$((failn + 1)); fi; }
t "parentheses are balanced outside comments and strings" "python3 -I -c '
import re,sys
s=\"\".join(l for l in open(sys.argv[1]) if not l.lstrip().startswith(\";\"))
s=re.sub(r\"\\\"[^\\\"]*\\\"\",\"\",s)
d=0
for c in s:
    d+=(c==\"(\")-(c==\")\")
    if d<0: sys.exit(1)
sys.exit(d!=0)' '$f'"
for d in /opt /srv /root /usr/local /var/opt /var/srv /var/roothome /var/usrlocal; do
	t "filecon for $d/.snapshots gives snapperd_data_t" "grep -E '^\(filecon \"$d/\[\.\]snapshots\(/\.\*\)\?\" any \(system_u object_r snapperd_data_t ' '$f' >/dev/null"
done
[ "$failn" = 0 ]
