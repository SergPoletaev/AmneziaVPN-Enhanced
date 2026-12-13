"""Windows DLL smoke: native C ABI, generated profile, DNS and restart.

All network endpoints are loopback or TEST-NET addresses. No installer,
TUN, system DNS, route or firewall changes. No real credentials.
"""
import ctypes as c
import ipaddress
import json
import os
from pathlib import Path
import socket
import struct
import sys
import time

dll=c.CDLL(str(Path(sys.argv[1]).resolve()))
free=dll.amnezia_xray_free
free.argtypes=[c.c_void_p]
free.restype=None
def configure_api(name,args):
    fn=getattr(dll,name)
    fn.argtypes=args
    fn.restype=c.c_void_p
    return fn
compile_profile=configure_api("vopren_xray_compile_domain_profile",[c.c_char_p,c.c_char_p,c.POINTER(c.c_void_p)])
configure=configure_api("amnezia_xray_configure",[c.c_char_p])
start=configure_api("amnezia_xray_start",[])
stop=configure_api("amnezia_xray_stop",[])
# Existing native ABI exports remain available.
assert getattr(dll,"amnezia_xray_setsockcallback")
assert getattr(dll,"amnezia_xray_setloghandler")
store_setter=getattr(dll,"vopren_xray_set_stable_store",None)
def consume(p):
    if not p: return None
    try: return c.string_at(p)
    finally: free(p)
def check(p):
    error=consume(p)
    if error: raise RuntimeError(error.decode("utf-8",errors="replace"))
def encode(v): return json.dumps(v,separators=(",",":")).encode()
with socket.socket() as s:
    s.bind(("127.0.0.1",0))
    port=s.getsockname()[1]
native={"log":{"loglevel":"error"},"inbounds":[{"listen":"127.0.0.1","port":port,"protocol":"socks","settings":{"auth":"password","udp":True,"accounts":[{"user":"fixture","pass":"fixture"}]}}],"outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"192.0.2.10","port":443,"users":[{"id":"a33ca7b4-59a5-43f0-8dc5-7303fb621e67","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"fixture.example.com","allowInsecure":False}}}]}
opts={"interfaceIndex":int(os.environ["VOPREN_TEST_IFINDEX"]),"directDNS":"192.0.2.53","vpnDNS":"198.51.100.53","direct":["domain:ru","full:vk.com"],"vpnOnly":["full:private.ru"]}
out=c.c_void_p()
check(compile_profile(encode(native),encode(opts),c.byref(out)))
assert out.value
compiled=consume(out.value)
parsed=json.loads(compiled)
assert parsed["outbounds"][1]["settings"]==native["outbounds"][0]["settings"]
assert parsed["outbounds"][1]["streamSettings"]["tlsSettings"]==native["outbounds"][0]["streamSettings"]["tlsSettings"]
assert parsed["outbounds"][1]["streamSettings"]["sockopt"]["interface"]
for invalid in [dict(opts,interfaceIndex=0),dict(opts,interfaceIndex=2147483647),dict(opts,directDNS="invalid"),dict(opts,unexpected=True)]:
    out=c.c_void_p()
    error=consume(compile_profile(encode(native),encode(invalid),c.byref(out)))
    assert error and not out.value,"invalid options accepted"
# Reject ambiguous or alternate-path profile inputs through the actual C ABI.
import copy
for change in ("insecure","bad-port","empty-id","alternate-download","duplicate"):
    bad=copy.deepcopy(native)
    outbound=bad["outbounds"][0]
    stream=outbound["streamSettings"]
    if change=="insecure":stream["tlsSettings"]["allowInsecure"]=True
    elif change=="bad-port":outbound["settings"]["vnext"][0]["port"]=0
    elif change=="empty-id":outbound["settings"]["vnext"][0]["users"][0]["id"]=""
    elif change=="alternate-download":
        stream["network"]="xhttp"
        stream["xhttpSettings"]={"path":"/fixture","extra":{"downloadSettings":{"address":"192.0.2.99"}}}
    raw=encode(bad)
    if change=="duplicate":raw=raw.replace(b'"security":"tls"',b'"security":"none","Security":"tls"',1)
    if os.environ.get("VOPREN_REQUIRE_CRASH_RECOVERY")=="1":
        out=c.c_void_p()
        assert consume(compile_profile(raw,encode(opts),c.byref(out))) and not out.value,change
print("Native C profile preflight, ownership, preserved VLESS TLS and rejected options PASS",flush=True)
if os.environ.get("VOPREN_REQUIRE_DUAL_MODE_COMPILER")=="1":
    forward=dict(opts,direct=[],vpnOnly=["domain:ru","full:vk.com"],defaultDirect=True)
    out=c.c_void_p()
    check(compile_profile(encode(native),encode(forward),c.byref(out)))
    policy=json.loads(consume(out.value))
    rules=policy["routing"]["rules"]
    assert rules[-1]["outboundTag"]=="vopren-direct"
    assert rules[-2]["outboundTag"]=="vopren-block" and rules[-2]["ip"]==["198.18.0.0/15"]
    assert any(x.get("domain")==forward["vpnOnly"] and x["outboundTag"]=="vopren-vpn" for x in rules)
    assert policy["dns"]["servers"][-1]["tag"]=="vopren-dns-direct"
    assert any(x.get("domains")==forward["vpnOnly"] and x.get("tag")=="vopren-dns-vpn" for x in policy["dns"]["servers"])
    for bad in [dict(forward,vpnOnly=[]),dict(forward,direct=["domain:ru"])]:
        out=c.c_void_p()
        assert consume(compile_profile(encode(native),encode(bad),c.byref(out))) and not out.value
    print("Native VLESS forward-only policy and matching DNS preflight PASS (no activation)",flush=True)
if store_setter:
    store_setter=configure_api("vopren_xray_set_stable_store",[c.c_char_p])
    # Preflight only: no Wintun creation or system route mutation.
    import subprocess
    index=opts["interfaceIndex"]
    cmd=f"(Get-NetIPAddress -InterfaceIndex {index} -AddressFamily IPv4 | Where-Object {{ $_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*' }} | Select-Object -First 1).IPAddress"
    source=subprocess.check_output(["powershell.exe","-NoProfile","-NonInteractive","-Command",cmd],text=True).strip()
    assert ipaddress.ip_address(source).version==4
    tunopts=dict(opts,nativeTun=True,sourceIPv4=source)
    out=c.c_void_p()
    check(compile_profile(encode(native),encode(tunopts),c.byref(out)))
    tun=json.loads(consume(out.value))
    assert len(tun["inbounds"])==1 and tun["inbounds"][0]["protocol"]=="tun"
    assert all(tun["outbounds"][i]["sendThrough"]==source for i in (1,2,3))
    check(store_setter(os.environ["VOPREN_EXPERIMENTAL_FAKEDNS_STORE"].encode("utf-8")))
elif os.environ.get("VOPREN_REQUIRE_NATIVE_STORE_ABI")=="1":
    raise AssertionError("Integrated native store ABI missing")
def read(s,n):
    b=bytearray()
    while len(b)<n:
        part=s.recv(n-len(b))
        if not part: raise EOFError("short socket response")
        b+=part
    return bytes(b)
def query(domain):
    with socket.create_connection(("127.0.0.1",port),timeout=5) as s:
        s.settimeout(5)
        s.sendall(b"\x05\x01\x02")
        assert read(s,2)==b"\x05\x02"
        s.sendall(b"\x01\x07fixture\x07fixture")
        assert read(s,2)==b"\x01\x00"
        # DNS is intercepted inside the core before any external connection.
        s.sendall(b"\x05\x01\x00\x01"+socket.inet_aton("203.0.113.53")+b"\x00\x35")
        r=read(s,4);assert r[:2]==b"\x05\x00",r
        if r[3]==1: read(s,4)
        elif r[3]==4: read(s,16)
        elif r[3]==3: read(s,read(s,1)[0])
        else: raise AssertionError("unexpected SOCKS reply")
        read(s,2)
        name=b"".join(bytes([len(x)])+x.encode("ascii") for x in domain.split("."))+b"\x00"
        request=struct.pack("!6H",0x7321,0x0100,1,0,0,0)+name+struct.pack("!HH",1,1)
        s.sendall(struct.pack("!H",len(request))+request)
        reply=read(s,struct.unpack("!H",read(s,2))[0])
        ident,flags,qd,an,ns,ar=struct.unpack("!6H",reply[:12])
        assert ident==0x7321 and flags&0x8000 and flags&0xf==0 and qd==1 and an==1 and ns==ar==0,reply.hex()
        # Parse compressed or uncompressed answer name safely.
        pos=12
        def skip_name(pos):
            while pos<len(reply):
                n=reply[pos];pos+=1
                if n==0:return pos
                if n&0xc0==0xc0:return pos+1
                assert n<=63
                pos+=n
            raise AssertionError("bad DNS name")
        pos=skip_name(pos)+4
        pos=skip_name(pos)
        typ,cls,ttl,rdlen=struct.unpack("!HHIH",reply[pos:pos+10])
        assert (typ,cls,rdlen)==(1,1,4)
        ip=ipaddress.ip_address(reply[pos+10:pos+14])
        assert ip in ipaddress.ip_network("198.18.0.0/15")
        return str(ip)
# Optional destructive-process fixture, never touches system routes.
# The parent owns this isolated store; child exits without closing the engine.
if os.environ.get("VOPREN_STORE_CRASH_CHILD")=="1":
    check(configure(compiled));check(start())
    print(json.dumps({"crash_mapping":query("recovery.ru")}),flush=True)
    if os.environ.get("VOPREN_STORE_CRASH_HOLD")=="1":
        # Keep the kernel owner handle live while parent challenges it.
        time.sleep(60)
    os._exit(0)
if os.environ.get("VOPREN_REQUIRE_CRASH_RECOVERY")=="1":
    import subprocess
    env=dict(os.environ,VOPREN_STORE_CRASH_CHILD="1",VOPREN_STORE_CRASH_HOLD="1")
    child=subprocess.Popen([sys.executable,__file__,sys.argv[1]],env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    try:
        for line in child.stdout:
            if line.startswith('{"crash_mapping"'):
                crash_ip=json.loads(line)["crash_mapping"];break
        else:raise AssertionError("child did not allocate mapping")
        assert (Path(os.environ["VOPREN_EXPERIMENTAL_FAKEDNS_STORE"])/"mapping.lock").exists()
        assert child.poll() is None,"owner process exited prematurely"
        # Configure constructs the core but Holder.Start acquires the
        # journal's exclusive OS handle. Test the actual acquisition.
        check(configure(compiled))
        try:
            error=consume(start())
            assert error and b"stable DNS OS ownership unavailable" in error, (
                "expected exclusive ownership rejection",error)
            assert child.poll() is None,"owner disappeared during challenge"
        finally:
            check(stop())
        print("Concurrent live owner correctly rejected at engine Start",flush=True)
    finally:
        child.kill();child.wait(timeout=10)
    assert (Path(os.environ["VOPREN_EXPERIMENTAL_FAKEDNS_STORE"])/"mapping.lock").exists(),"abrupt termination did not leave marker"
    check(configure(compiled))
    try:
        check(start())
        assert query("recovery.ru")==crash_ip,"mapping changed after process crash"
    finally:
        check(stop())
    print("Real Windows process termination, live writer exclusion and intact journal recovery PASS",flush=True)
# Old ABI configure/start/stop with the generated config and actual
# authenticated SOCKS TCP DNS. State directory supplied only to this process.
seen={}
for cycle in range(2):
    check(configure(compiled))
    try:
        check(start())
        for domain in ["ya.ru","chatgpt.com","private.ru","vk.com"]:
            got=query(domain)
            if cycle==0: seen[domain]=got
            else: assert got==seen[domain],"mapping changed across DLL restart"
        assert len(set(seen.values()))==len(seen)
    finally:
        check(stop())
    assert not (Path(os.environ["VOPREN_EXPERIMENTAL_FAKEDNS_STORE"])/"mapping.lock").exists(),"store still locked"
print("Native DLL configure/start/stop, authenticated SOCKS DNS, persistent restart PASS",flush=True)

if store_setter:
    check(store_setter(b""))
    print("Native TUN config preflight and explicit stable-store C ABI PASS",flush=True)
