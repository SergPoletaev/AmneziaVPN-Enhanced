"""Experimental patch for a disposable copy of pinned Xray, not the installed client."""
from pathlib import Path
import sys
import stat

p = Path(sys.argv[1]) / "transport/internet/system_dialer.go"
s = p.read_text(encoding="utf-8")
for target, log in [("destAddr.String()", "LogInfo"), ("address", "LogInfoInner")]:
    old = (
        '\t\t\treturn c.Control(func(fd uintptr) {\n'
        '\t\t\t\tif sockopt != nil {\n'
        f'\t\t\t\t\tif err := applyOutboundSocketOptions(network, {target}, fd, sockopt); err != nil {{\n'
        f'\t\t\t\t\t\terrors.{log}(ctx, err, "failed to apply socket options")\n'
        '\t\t\t\t\t}\n'
        '\t\t\t\t}\n'
        '\t\t\t})'
    )
    new = (
        '\t\t\tvar optionErr error\n'
        '\t\t\tcontrolErr := c.Control(func(fd uintptr) {\n'
        '\t\t\t\tif sockopt != nil {\n'
        f'\t\t\t\t\tif err := applyOutboundSocketOptions(network, {target}, fd, sockopt); err != nil {{\n'
        '\t\t\t\t\t\tif sockopt.Interface != "" {\n'
        '\t\t\t\t\t\t\toptionErr = err\n'
        '\t\t\t\t\t\t}\n'
        f'\t\t\t\t\t\terrors.{log}(ctx, err, "failed to apply socket options")\n'
        '\t\t\t\t\t}\n'
        '\t\t\t\t}\n'
        '\t\t\t})\n'
        '\t\t\tif controlErr != nil {\n'
        '\t\t\t\treturn controlErr\n'
        '\t\t\t}\n'
        '\t\t\treturn optionErr'
    )
    if s.count(old) != 1:
        raise SystemExit(f"Unexpected pinned source anchor: {target}")
    s = s.replace(old, new)
# Go module-cache copies preserve read-only attributes on Windows.
# Only unlock the target in the disposable copy, after both anchors validate.
p.chmod(p.stat().st_mode | stat.S_IWRITE)
p.write_text(s, encoding="utf-8")
print("Patched TCP and UDP explicit-interface error propagation")
