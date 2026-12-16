"""Exact installed RC13 DLL: actual Windows TUN packet gate.
Only synthetic /24 and DNS /32 routes; no system DNS or default route changes.
No real VPN service, provider credentials, WFP changes, or external traffic.
"""
import ctypes as c
import ipaddress
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import threading
import time

if not (os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("RUNNER_OS")=="Windows" and os.environ.get("GITHUB_REPOSITORY")=="SergPoletaev/AmneziaVPN-Enhanced"):
    raise SystemExit("Disposable GitHub runner only")
assert c.windll.shell32.IsUserAnAdmin()
dllpath=Path(sys.argv[1]).resolve()
store=Path(sys.argv[2]).resolve()
assert dllpath.name.lower()=="amnezia_xray.dll" and store.is_dir()
# The pinned wintun-go loader searches the executable's directory and
# System32, not PATH or AddDllDirectory. Python's executable is elsewhere.
# Explicitly preload the exact installed driver DLL by absolute path and
# retain its handle for the lifetime of the fixture. Never copy to System32.
wintunpath=dllpath.with_name("wintun.dll")
assert wintunpath.is_file()
kernel=c.WinDLL("kernel32.dll",use_last_error=True)
getmodule=kernel.GetModuleHandleW
getmodule.argtypes=[c.c_wchar_p];getmodule.restype=c.c_void_p
modulepath=kernel.GetModuleFileNameW
modulepath.argtypes=[c.c_void_p,c.POINTER(c.c_wchar),c.c_uint32];modulepath.restype=c.c_uint32
def verify_loaded_driver(handle):
    buf=c.create_unicode_buffer(32768)
    n=modulepath(handle,buf,len(buf))
    assert 0<n<len(buf) and Path(buf.value).resolve()==wintunpath.resolve(),"unexpected loaded Wintun path"
existing=getmodule("wintun.dll")
if existing:verify_loaded_driver(existing)
# DLL_LOAD_DIR | SYSTEM32, no writable cwd/PATH search.
wintun=c.WinDLL(str(wintunpath),winmode=0x00000100|0x00000800)
verify_loaded_driver(wintun._handle)
assert getmodule("wintun.dll")==wintun._handle
assert wintun.WintunCreateAdapter and wintun.WintunStartSession
print("Verified exact installed Wintun module loaded in Python harness",flush=True)
dll=c.CDLL(str(dllpath),winmode=0x00000100|0x00000800)
def api(name,args):
    fn=getattr(dll,name);fn.argtypes=args;fn.restype=c.c_void_p;return fn
free=dll.amnezia_xray_free;free.argtypes=[c.c_void_p];free.restype=None
def consume(p):
    if not p:return None
    try:return c.string_at(p)
    finally:free(p)
def check(p):
    error=consume(p)
    if error:raise RuntimeError(error.decode("utf-8",errors="replace"))
def enc(obj):return json.dumps(obj,separators=(",",":")).encode()
compile_profile=api("vopren_xray_compile_domain_profile",[c.c_char_p,c.c_char_p,c.POINTER(c.c_void_p)])
set_store=api("vopren_xray_set_stable_store",[c.c_char_p])
configure=api("amnezia_xray_configure",[c.c_char_p])
start=api("amnezia_xray_start",[])
stop=api("amnezia_xray_stop",[])
pool=ipaddress.ip_network("198.18.0.0/24")
dns="169.254.254.2"
gateway="169.254.254.1"
def ps(command):
    return subprocess.check_output(["powershell.exe","-NoProfile","-NonInteractive","-Command",command],text=True,timeout=15).strip()
def route_inventory():
    return json.loads(ps("$r=@(Get-NetRoute -AddressFamily IPv4 | Select-Object DestinationPrefix,InterfaceIndex,NextHop,RouteMetric); ConvertTo-Json -InputObject $r -Compress"))
def conflicts():
    return [r for r in route_inventory() if (ipaddress.ip_network(r["DestinationPrefix"],strict=False).prefixlen>=8 and (ipaddress.ip_network(r["DestinationPrefix"],strict=False).overlaps(pool) or ipaddress.ip_address(dns) in ipaddress.ip_network(r["DestinationPrefix"],strict=False) or ipaddress.ip_address(gateway) in ipaddress.ip_network(r["DestinationPrefix"],strict=False)))]
def adapter_exists():
    return ps("if (Get-NetAdapter -Name VoPreNPacketLab -IncludeHidden -ErrorAction SilentlyContinue) {'present'} else {'absent'}")=="present"
assert not adapter_exists() and not conflicts(),"fixture route/adapter already exists"
baseline=[r for r in route_inventory() if r["DestinationPrefix"] in ("0.0.0.0/0","0.0.0.0/1","128.0.0.0/1")]
native={"inbounds":[{"listen":"127.0.0.1","port":10808,"protocol":"socks","settings":{"udp":True,"auth":"password","accounts":[{"user":"fixture","pass":"fixture"}]}}],"outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"192.0.2.10","port":443,"users":[{"id":"a33ca7b4-59a5-43f0-8dc5-7303fb621e67","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"fixture.example.com","allowInsecure":False}}}]}
opts={"interfaceIndex":int(os.environ["VOPREN_TEST_IFINDEX"]),"sourceIPv4":os.environ["VOPREN_TEST_IFIP"],"nativeTun":True,"directDNS":"192.0.2.53","vpnDNS":"198.51.100.53","direct":["domain:ru","full:vk.com"],"vpnOnly":["full:private.ru"]}
out=c.c_void_p();check(compile_profile(enc(native),enc(opts),c.byref(out)))
assert out.value
cfg=json.loads(consume(out.value))
# Only modify the disposable fixture; preserve the actual routing rule ordering.
# Marker outbounds never send external packets. Test the OS/TUN dispatcher,
# not the already-tested real VLESS transport or physical interface binding.
settings=cfg["inbounds"][0]["settings"]
settings.update(name="VoPreNPacketLab",gateway=[gateway+"/32"],dns=[],autoSystemRoutingTable=[str(pool),dns+"/32"])
cfg["fakedns"]={"ipPool":str(pool),"poolSize":64}
servers=[]
def marker(label):
    s=socket.socket();s.bind(("127.0.0.1",0));s.listen(8);s.settimeout(.2)
    servers.append(s)
    def work():
        while True:
            try:conn,_=s.accept()
            except socket.timeout:continue
            except OSError:return
            with conn:
                conn.settimeout(2)
                try:
                    conn.recv(4096)
                    conn.sendall(b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: "+str(len(label)).encode()+b"\r\n\r\n"+label)
                except OSError:pass
    threading.Thread(target=work,daemon=True).start()
    return s.getsockname()[1]
for tag,label in (("vopren-direct",b"DIRECT"),("vopren-vpn",b"VPN")):
    port=marker(label)
    idx=next(i for i,o in enumerate(cfg["outbounds"]) if o["tag"]==tag)
    cfg["outbounds"][idx]={"tag":tag,"protocol":"freedom","settings":{"redirect":f"127.0.0.1:{port}","finalRules":[{"action":"allow","ip":["127.0.0.1/32"]},{"action":"block","blockDelay":"0"}]}}
# Make accidental real DNS/external egress impossible in the fixture.
idx=next(i for i,o in enumerate(cfg["outbounds"]) if o["tag"]=="vopren-direct-dns-out")
cfg["outbounds"][idx]={"tag":"vopren-direct-dns-out","protocol":"blackhole"}
def read(s,n):
    b=bytearray()
    while len(b)<n:
        d=s.recv(n-len(b))
        if not d:raise EOFError("short TCP reply")
        b.extend(d)
    return bytes(b)
def query(domain,tcp):
    q=struct.pack("!6H",0x4321,0x0100,1,0,0,0)+b"".join(bytes([len(p)])+p.encode() for p in domain.split("."))+b"\x00"+struct.pack("!HH",1,1)
    with socket.socket(socket.AF_INET,socket.SOCK_STREAM if tcp else socket.SOCK_DGRAM) as s:
        s.settimeout(4)
        s.connect((dns,53))
        if tcp:
            s.sendall(struct.pack("!H",len(q))+q);r=read(s,struct.unpack("!H",read(s,2))[0])
        else:
            s.send(q);r=s.recv(4096)
    ident,flags,qd,an,ns,ar=struct.unpack("!6H",r[:12])
    assert ident==0x4321 and flags&0x8000 and flags&15==0 and qd==an==1 and ns==ar==0,r.hex()
    def skip(p):
        while p<len(r):
            n=r[p];p+=1
            if n==0:return p
            if n&0xc0==0xc0:return p+1
            assert n<=63;p+=n
        raise ValueError("bad DNS name")
    p=skip(skip(12)+4)
    assert struct.unpack("!HHIH",r[p:p+10])[:2]==(1,1)
    ip=ipaddress.ip_address(r[p+10:p+14]);assert ip in pool
    return str(ip)
def http(ip,host):
    with socket.create_connection((ip,80),timeout=4) as s:
        s.settimeout(4);s.sendall(f"GET / HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n".encode())
        data=b""
        while True:
            part=s.recv(4096)
            if not part:break
            data+=part
            if b"\r\n\r\n" in data:
                head,body=data.split(b"\r\n\r\n",1)
                if body in (b"DIRECT",b"VPN"):return body
        return data
def wait_clean():
    for _ in range(15):
        if not adapter_exists() and not conflicts():return
        time.sleep(.3)
    raise RuntimeError("fixture adapter/routes remain")
seen={}
try:
    check(set_store(str(store).encode("utf-8")))
    for cycle in range(2):
        check(configure(enc(cfg)))
        try:
            check(start())
            verify_loaded_driver(getmodule("wintun.dll"))
            for name,label,spoof in (("ya.ru",b"DIRECT","chatgpt.com"),("vk.com",b"DIRECT","vk.com"),("private.ru",b"VPN","ya.ru"),("chatgpt.com",b"VPN","ya.ru")):
                a=query(name,False);b=query(name,True);assert a==b
                if cycle:assert a==seen[name],"synthetic mapping changed"
                else:seen[name]=a
                assert http(a,spoof)==label,(name,label)
            assert len(set(seen.values()))==4
            print(f"Cycle {cycle+1}: actual Windows TUN UDP/TCP DNS, direct/VPN markers and spoof isolation PASS",flush=True)
            assert sorted(str(r) for r in route_inventory() if r["DestinationPrefix"] in ("0.0.0.0/0","0.0.0.0/1","128.0.0.0/1"))==sorted(str(r) for r in baseline),"default routes changed"
        finally:
            check(stop())
        wait_clean()
        assert not (store/"mapping.lock").exists()
    check(set_store(b""))
    print("Actual installed RC13 Wintun packet path and two clean restarts PASS",flush=True)
finally:
    for s in servers:s.close()
