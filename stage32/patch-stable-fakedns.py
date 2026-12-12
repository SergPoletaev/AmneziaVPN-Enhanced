"""Install the opt-in stable IPv4 mapping experiment into a disposable core."""
from pathlib import Path
import shutil
import stat
import sys

root = Path(sys.argv[1]) / "app/dns/fakedns"
p = root / "fake.go"
s = p.read_text(encoding="utf-8")
def replace(old, new):
    global s
    if s.count(old) != 1:
        raise SystemExit(f"Unexpected pinned FakeDNS anchor: {old[:100]}")
    s = s.replace(old, new)
replace('\t"math/big"\n', '\t"math/big"\n\t"os"\n')
replace('\tconfig *FakeDnsPool\n', '\tconfig *FakeDnsPool\n\tstable *stableStore\n')
replace('\t// nothing to do for now, just wait GC\n\treturn nil',
        '\tfkdns.mu.Lock()\n\tdefer fkdns.mu.Unlock()\n\tif fkdns.stable != nil {\n\t\terr := fkdns.stable.close()\n\t\tfkdns.stable.failed = true\n\t\treturn err\n\t}\n\treturn nil')
replace('\tfkdns.ipRange = ipRange\n\treturn nil',
        '\tfkdns.ipRange = ipRange\n\tif dir := os.Getenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE"); dir != "" {\n\t\tstore, err := openStableStore(dir, ipPoolCidr, lruSize)\n\t\tif err != nil { return err }\n\t\tfkdns.stable = store\n\t}\n\treturn nil')
replace('\tdefer fkdns.mu.Unlock()\n\tif v, ok := fkdns.domainToIP.Get(domain); ok {',
        '\tdefer fkdns.mu.Unlock()\n\tif fkdns.stable != nil { return fkdns.stable.allocate(domain) }\n\tif v, ok := fkdns.domainToIP.Get(domain); ok {')
replace('\tif k, ok := fkdns.domainToIP.GetKeyFromValue(ip); ok {',
        '\tfkdns.mu.Lock()\n\tdefer fkdns.mu.Unlock()\n\tif fkdns.stable != nil {\n\t\tif fkdns.stable.failed { return "" }\n\t\treturn fkdns.stable.byIP[ip.String()]\n\t}\n\tif k, ok := fkdns.domainToIP.GetKeyFromValue(ip); ok {')
dest = root / "vopren_stable.go"
if dest.exists():
    raise SystemExit("Unexpected preexisting experimental file")
p.chmod(p.stat().st_mode | stat.S_IWRITE)
p.write_text(s, encoding="utf-8")
root.chmod(root.stat().st_mode | stat.S_IWRITE)
shutil.copyfile(Path(__file__).with_name("stable-fakedns.go"), dest)
for platform in ("windows", "other"):
    shutil.copyfile(Path(__file__).with_name(f"stable-owner-{platform}.go"), root / f"vopren_owner_{platform}.go")
print("Installed opt-in persistent no-reuse FakeDNS experiment")
