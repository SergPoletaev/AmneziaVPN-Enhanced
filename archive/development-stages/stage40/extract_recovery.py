"""Extract the exact RC14 persistent-fence inspection/removal implementation.
No Qt, no filter installation, no arbitrary GUID input in the generated tool.
"""
from pathlib import Path
import sys

def section(text, start, end):
    if text.count(start) != 1:
        raise ValueError("unexpected start anchor " + start)
    offset = text.index(start)
    finish = text.index(end, offset)
    return text[offset:finish]

source = Path(sys.argv[1]).read_text(encoding="utf-8")
expected = Path(sys.argv[2]).read_text(encoding="utf-8")
if source != expected:
    raise SystemExit("exact packaged header differs from pinned repository source")
public = section(source, "    static bool recoverAbandoned()", "    // Phase 1:")
private = section(source, "    static HANDLE acquireMutex()", "    static bool addDeny(")
remove = section(source, "    static bool removeFence()", "    bool dropDynamic()")
key = section(source, "    static GUID layerKey()", "    static FWPM_FILTER_CONDITION0 base")
out = "// Generated from verified RC14 package header. Do not edit.\n#pragma once\n"
out += "class Rc14Fence final {\npublic:\n" + public + "private:\n" + private + remove + key + "};\n"
if "FwpmFilterAdd0" in out or "FwpmSubLayerAdd0" in out:
    raise SystemExit("recovery cannot create WFP objects")
Path(sys.argv[3]).write_text(out,encoding="utf-8",newline="\n")
