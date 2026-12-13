"""Real app-scoped WFP gate: both families, TCP/UDP, new and established sockets."""
import contextlib
import json
import os
from pathlib import Path
import queue
import secrets
import socket
import subprocess
import sys
import threading
import time
import uuid

CASES = [(4, "tcp"), (4, "udp"), (6, "tcp"), (6, "udp")]
BLOCK_ERRORS = {"10013", "10053", "10054", "10060"}


class Echo:
    def __init__(self, family, proto):
        self.family, self.proto = family, proto
        self.host = "127.0.0.1" if family == 4 else "::1"
        self.sock = socket.socket(socket.AF_INET if family == 4 else socket.AF_INET6,
                                  socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM)
        self.sock.bind((self.host, 0))
        self.port = self.sock.getsockname()[1]
        self.sock.settimeout(.2)
        if proto == "tcp":
            self.sock.listen(16)
        self.stop = threading.Event()
        self.seen = set()
        self.lock = threading.Lock()
        self.thread = threading.Thread(target=self.serve, daemon=True)
        self.thread.start()

    def record(self, data):
        with self.lock:
            self.seen.add(data)

    def received(self, nonce):
        with self.lock:
            return nonce.encode() in self.seen

    def tcp_client(self, conn):
        with conn:
            conn.settimeout(.2)
            data = bytearray()
            while not self.stop.is_set():
                try:
                    part = conn.recv(32-len(data))
                    if not part:
                        return
                    data.extend(part)
                    if len(data)==32:
                        self.record(bytes(data))
                        conn.sendall(data)
                        data.clear()
                except TimeoutError:
                    continue
                except OSError:
                    return

    def serve(self):
        while not self.stop.is_set():
            try:
                if self.proto == "tcp":
                    conn, _ = self.sock.accept()
                    threading.Thread(target=self.tcp_client, args=(conn,), daemon=True).start()
                else:
                    data, addr = self.sock.recvfrom(1024)
                    self.record(data)
                    self.sock.sendto(data, addr)
            except TimeoutError:
                continue
            except OSError:
                return

    def control(self):
        with socket.socket(self.sock.family, self.sock.type) as sock:
            sock.settimeout(2)
            sock.connect((self.host, self.port))
            nonce = secrets.token_hex(16).encode()
            sock.sendall(nonce)
            data = bytearray()
            while len(data)<len(nonce):
                part = sock.recv(len(nonce)-len(data))
                if not part:
                    raise AssertionError("control echo EOF")
                data.extend(part)
            if bytes(data)!=nonce:
                raise AssertionError("control echo mismatch")

    def close(self):
        self.stop.set()
        self.sock.close()
        self.thread.join(2)


class Marker:
    def __init__(self, exe):
        self.p = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, bufsize=1)
        self.lines = queue.Queue()
        def reader():
            for line in self.p.stdout:
                self.lines.put(line.strip())
            self.lines.put("PROCESS_EXIT")
        threading.Thread(target=reader, daemon=True).start()

    def command(self, text):
        self.p.stdin.write(text+"\n")
        self.p.stdin.flush()
        value=self.lines.get(timeout=6)
        print("marker", text.split()[0], value, flush=True)
        return value

    def close(self):
        if self.p.poll() is None:
            self.p.kill()
        self.p.wait(timeout=5)


def denied(value, echo, nonce=None):
    if not (value=="EOF" or (value.startswith("ERROR ") and value.split()[-1] in BLOCK_ERRORS)):
        raise AssertionError("expected network denial, got "+value)
    if nonce is not None:
        # Independent receiver is the authority: no payload may reach it.
        time.sleep(.15)
        if echo.received(nonce):
            raise AssertionError("payload reached server despite apparent denial")


def exercise(marker, echo, allow, new_socket=True):
    if new_socket:
        if marker.command("close")!="OK":
            raise AssertionError("marker close failed")
        value=marker.command(f"open {echo.family} {echo.proto} {echo.port}")
        if value!="OK":
            if allow:
                raise AssertionError("connection rejected: "+value)
            denied(value,echo)
            return
    nonce=secrets.token_hex(16)
    value=marker.command("ping "+nonce)
    if allow:
        if value!="OK" or not echo.received(nonce):
            raise AssertionError("marker echo failed")
    else:
        denied(value,echo,nonce)


def run(fence, marker, report_path):
    report={"scope":"dedicated marker application only; IPv4 and IPv6 ALE connect",
            "baseline":False,"blocked_new":False,"allowed":False,"owner_crashed":False,
            "blocked_established":False,"blocked_after_crash":False,"replacement":False,
            "control_unaffected":False,"blocked_after_close":False,"cleanup":False,
            "restored":False,"vpn_fail_closed_verified":False,"passed":False,"error":None}
    owner=None
    args=["{"+str(uuid.uuid4())+"}" for _ in range(5)]+[marker]
    def cmd(mode, expect_success=True):
        p=subprocess.run([fence,mode,*args],capture_output=True,text=True,timeout=15)
        print(mode,p.stdout.strip(),p.stderr.strip(),flush=True)
        if bool(p.returncode)==expect_success:
            raise RuntimeError(f"{mode}: unexpected exit {p.returncode}")
        return p.stdout.strip()
    def state(expected):
        if cmd("inspect")!="STATE "+expected:
            raise AssertionError("WFP object state mismatch")
    def start_owner():
        nonlocal owner
        owner=subprocess.Popen([fence,"permit",*args],stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT,text=True)
        ready=queue.Queue()
        threading.Thread(target=lambda: ready.put(owner.stdout.readline().strip()),daemon=True).start()
        if ready.get(timeout=15)!="READY":
            raise RuntimeError("dynamic permit initialization failed")
        state("1 1 1 1 1")
    def end_owner(crash):
        nonlocal owner
        if crash:
            owner.kill()
        else:
            owner.stdin.write("stop\n");owner.stdin.flush()
        code=owner.wait(timeout=10)
        if (code==0)==crash:
            raise AssertionError("unexpected owner exit")
        owner=None
        deadline=time.monotonic()+10
        while time.monotonic()<deadline:
            if cmd("inspect")=="STATE 1 1 1 0 0":
                return
            time.sleep(.2)
        raise TimeoutError("dynamic permission was not revoked")
    with contextlib.ExitStack() as stack:
        echoes=[];markers=[]
        try:
            for family,proto in CASES:
                echo=Echo(family,proto);stack.callback(echo.close);echoes.append(echo)
                client=Marker(marker);stack.callback(client.close);markers.append(client)
            def all_cases(allow,new_socket=True):
                for client,echo in zip(markers,echoes):
                    print(f"CASE IPv{echo.family} {echo.proto} allow={allow} new={new_socket}",flush=True)
                    exercise(client,echo,allow,new_socket)
            state("0 0 0 0 0")
            all_cases(True);report["baseline"]=True
            cmd("install");state("1 1 1 0 0")
            all_cases(False);report["blocked_new"]=True
            for echo in echoes:echo.control()
            start_owner();all_cases(True);report["allowed"]=True
            # Recovery while the lease is live must refuse to remove the fence.
            cmd("remove",expect_success=False);state("1 1 1 1 1")
            end_owner(True);report["owner_crashed"]=True
            all_cases(False,False);report["blocked_established"]=True
            all_cases(False);report["blocked_after_crash"]=True
            for echo in echoes:echo.control()
            report["control_unaffected"]=True
            start_owner();all_cases(True);report["replacement"]=True
            end_owner(False);all_cases(False);report["blocked_after_close"]=True
        except Exception as exc:
            report["error"]=repr(exc)
        finally:
            try:
                if owner is not None and owner.poll() is None:
                    owner.kill();owner.wait(timeout=10)
                deadline=time.monotonic()+10
                while cmd("inspect")=="STATE 1 1 1 1 1":
                    if time.monotonic()>=deadline:raise TimeoutError("cleanup deadline")
                    time.sleep(.2)
                cmd("remove");state("0 0 0 0 0");report["cleanup"]=True
                if len(echoes)==len(CASES) and len(markers)==len(CASES):
                    all_cases(True);report["restored"]=True
            except Exception as exc:
                report["error"]=(report["error"] or "")+"; cleanup: "+repr(exc)
            report["passed"]=report["error"] is None and all(report[k] for k in (
                "baseline","blocked_new","allowed","owner_crashed","blocked_established",
                "blocked_after_crash","replacement","control_unaffected","blocked_after_close","cleanup","restored"))
            Path(report_path).write_text(json.dumps(report,indent=2),encoding="utf-8")
            print(json.dumps(report,indent=2),flush=True)
    return 0 if report["passed"] else 1


def self_test():
    for family,proto in CASES:
        echo=Echo(family,proto)
        try:
            echo.control()
            try:
                denied("OK",echo)
            except AssertionError:
                pass
            else:
                raise AssertionError("positive reply accepted as denial")
        finally:
            echo.close()
    print("All four loopback transports and negative assertions PASS")


if __name__=="__main__":
    if sys.argv[1:]==["--self-test"]:
        self_test()
    elif (len(sys.argv)==4 and os.environ.get("GITHUB_ACTIONS")=="true"
          and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("RUNNER_OS")=="Windows"
          and os.environ.get("GITHUB_REPOSITORY")=="SergPoletaev/AmneziaVPN-Enhanced"):
        sys.exit(run(str(Path(sys.argv[1]).resolve()),str(Path(sys.argv[2]).resolve()),sys.argv[3]))
    else:
        raise SystemExit("Disposable hosted Windows only")
