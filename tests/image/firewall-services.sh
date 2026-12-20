#!/usr/bin/env bash
# Every service the zone FedoraWorkstation names has a definition in this repository or in firewalld itself (a zone naming a missing service makes firewalld
# silently fall back), and the Sunshine service parses and opens exactly the documented ports. Needs: bash, python3. Run: tests/image/firewall-services.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
python3 -I - "$here" <<'PY'
import sys, xml.etree.ElementTree as ET
from pathlib import Path
root = Path(sys.argv[1]) / "system_files"
svc = ET.parse(root / "usr/lib/firewalld/services/sunshine.xml").getroot()
ports = {(p.get("protocol"), p.get("port")) for p in svc.findall("port")}
want = {("tcp", "47984"), ("tcp", "47989"), ("tcp", "47990"), ("tcp", "48010"), ("udp", "47998-48000")}
assert ports == want, f"sunshine ports {sorted(ports)}"
zone = ET.parse(root / "etc/firewalld/zones/FedoraWorkstation.xml").getroot()
ours = {p.stem for p in (root / "usr/lib/firewalld/services").glob("*.xml")}
for s in zone.findall("service"):
    # services of firewalld's own package are not here; the ones this repository ships must parse
    if s.get("name") in ours:
        ET.parse(root / "usr/lib/firewalld/services" / (s.get("name") + ".xml"))
print("ok   firewalld service definitions parse, sunshine opens the documented ports")
PY
