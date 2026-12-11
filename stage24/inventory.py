"""Generate review inventory, not an unsafe global replacement."""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET
root=Path(sys.argv[1])
print("Visible branding review (includes legitimate upstream attribution and provider names):")
for p in sorted((root/"client/ui").rglob("*")):
    if p.suffix not in {".qml",".cpp",".h"}: continue
    for n,line in enumerate(p.read_text(encoding="utf-8",errors="replace").splitlines(),1):
        if re.search(r'(?:qsTr\(|\btr\(|\btitle\s*:|\btext\s*:|setToolTip|setWindowTitle|APPLICATION_NAME)',line) and re.search(r'Amnezia|Vopren',line):
            print(f"{p.relative_to(root)}:{n}: {line.strip()}")
print("\nUnfinished Russian translations (review before release):")
ts=ET.parse(root/"client/translations/amneziavpn_ru_RU.ts")
for c in ts.findall("context"):
    for m in c.findall("message"):
        t=m.find("translation")
        if t is None or t.get("type")=="unfinished" or (not "".join(t.itertext()).strip() and t.get("type") not in {"vanished","obsolete"}):
            print(c.findtext("name"),repr(m.findtext("source")))
