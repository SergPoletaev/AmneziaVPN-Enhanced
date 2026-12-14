"""Disposable direct marker/resolver and independent actual TUN clients."""
import http.client
import http.server
import ipaddress
import json
import os
from pathlib import Path
import runpy
import socket
import struct
import sys
import threading
import time

DNS = runpy.run_path(str(Path(__file__).resolve().parents[2] / "stage33/service-probe/dns_probe.py"))
NAMES = {"a.direct.test", "b.vpn.test"}


def reply(query, ip):
    if len(query) < 17 or query[2] & 0xf8 or query[4:6] != b"\x00\x01":
        return None
    pos, parts = 12, []
    while pos < len(query):
        size = query[pos]
        pos += 1
        if size == 0:
            break
        if size > 63 or pos + size > len(query):
            return None
        parts.append(query[pos:pos+size])
        pos += size
    else:
        return None
    if pos + 4 > len(query) or query[pos+2:pos+4] != b"\x00\x01":
        return None
    name = b".".join(parts).lower()
    typ = struct.unpack_from("!H", query, pos)[0]
    out = bytearray(query[:pos+4])
    out[2:4] = b"\x81\x80"
    out[6:12] = b"\0"*6
    if name not in {n.encode() for n in NAMES}:
        out[3] = 0x83
    elif typ == 1:
        out[7] = 1
        out += b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 30, 4) + ipaddress.IPv4Address(ip).packed
    return bytes(out)


def serve(ip, ready):
    if not ipaddress.IPv4Address(ip).is_private or ipaddress.IPv4Address(ip).is_loopback:
        raise ValueError("direct marker must be on disposable private runner interface")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as resolver:
        resolver.bind((ip, 0))
        class Marker(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                data = ("DIRECT-OK " + self.client_address[0] + ":" + str(self.client_address[1])).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            def log_message(self, *args):
                pass
        with http.server.ThreadingHTTPServer((ip, 18080), Marker) as server:
            def dns_loop():
                while True:
                    try:
                        q, addr = resolver.recvfrom(4096)
                        r = reply(q, ip)
                        if r is not None:
                            resolver.sendto(r, addr)
                    except OSError:
                        return
            threading.Thread(target=dns_loop, daemon=True).start()
            ready = Path(ready)
            tmp = ready.with_suffix(".tmp")
            tmp.write_text(json.dumps({"dns_port": resolver.getsockname()[1]}), encoding="utf-8")
            tmp.replace(ready)
            server.serve_forever()


def check(name, expected, direct):
    if name not in NAMES or expected not in ("direct", "tunnel"):
        raise ValueError("unexpected fixture case")
    start = time.perf_counter()
    udp = DNS["exchange"](name, False, ("169.254.254.2", 53))
    udp_ms = (time.perf_counter()-start)*1000
    start = time.perf_counter()
    tcp = DNS["exchange"](name, True, ("169.254.254.2", 53))
    tcp_ms = (time.perf_counter()-start)*1000
    if udp != tcp:
        raise AssertionError("synthetic TCP/UDP answers disagree")
    other = next(n for n in NAMES if n != name)
    start = time.perf_counter()
    conn = http.client.HTTPConnection(udp, 18080, timeout=4)
    try:
        # Deliberately conflicting HTTP Host must not override FakeDNS identity.
        conn.request("GET", "/awg-proof", headers={"Host": other, "Connection": "close"})
        response = conn.getresponse()
        body = response.read(512).decode("ascii")
        prefix = "DIRECT-OK "+direct+":" if expected=="direct" else "AWG-PEER-OK 10.253.72.1:"
        if response.status != 200 or not body.startswith(prefix) or not body[len(prefix):].isdigit():
            raise AssertionError("wrong outbound or source: "+body)
    finally:
        conn.close()
    print(json.dumps({"name": name, "path": expected, "mapping": udp, "marker": body,
                      "dns_udp_ms": round(udp_ms, 2), "dns_tcp_ms": round(tcp_ms, 2),
                      "payload_ms": round((time.perf_counter()-start)*1000, 2)}), flush=True)


def self_test():
    q = DNS["query_bytes"]("a.direct.test")
    r = reply(q, "10.253.72.2")
    assert r[-4:] == bytes([10,253,72,2]) and len(r)==len(q)+16 and r[7]==1
    assert all(reply(q[:n], "10.253.72.2") is None for n in range(len(q)))
    assert reply(DNS["query_bytes"]("not.allowed.test"), "10.253.72.2")[3] == 0x83
    print("Overlay DNS responder preflight PASS")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        if (os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted"
                or os.environ.get("RUNNER_OS") != "Windows" or os.environ.get("GITHUB_REPOSITORY") != "SergPoletaev/AmneziaVPN-Enhanced"):
            raise SystemExit("Disposable runner only")
        if len(sys.argv)==4 and sys.argv[1]=="serve":
            serve(*sys.argv[2:])
        elif len(sys.argv)==5 and sys.argv[1]=="check":
            check(*sys.argv[2:])
        else:
            raise SystemExit("Invalid fixture arguments")
