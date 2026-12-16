"""Strict FakeDNS allocation path for the disposable patched core only."""
from pathlib import Path
import stat
import sys

p = Path(sys.argv[1]) / "app/dns/dns.go"
s = p.read_text(encoding="utf-8")
def replace(old,new):
    global s
    if s.count(old)!=1:
        raise SystemExit(f"Unexpected pinned DNS anchor: {old[:80]}")
    s=s.replace(old,new)
replace('\t"fmt"\n','\t"fmt"\n\t"os"\n')
replace('\t// Static host lookup\n', '''\t// Experimental stable mode: synthetic lookups must never return real
\t// addresses, even on pool exhaustion or a static host hit.
\tif option.FakeEnable && os.Getenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE") != "" {
\t\tdomain = strings.ToLower(domain)
\t\tfor _, client := range s.sortClients(domain) {
\t\t\tif strings.EqualFold(client.Name(), "FakeDNS") {
\t\t\t\tips, ttl, err := client.QueryIP(s.ctx, domain, option)
\t\t\t\tif err != nil || len(ips) == 0 {
\t\t\t\t\treturn nil, 0, dns.ErrEmptyResponse
\t\t\t\t}
\t\t\t\treturn ips, ttl, nil
\t\t\t}
\t\t}
\t\treturn nil, 0, dns.ErrEmptyResponse
\t}

\t// Static host lookup
''')
p.chmod(p.stat().st_mode|stat.S_IWRITE)
p.write_text(s,encoding="utf-8")
print("Patched synthetic DNS lookups to prohibit real-address fallback")
