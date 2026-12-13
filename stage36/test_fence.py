"""Live WFP scoped fence gate. No VPN installation or system-wide rule."""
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


def scope_args(port):
    return ["{" + str(uuid.uuid4()) + "}" for _ in range(3)] + [str(port)]


def server_loop(listener, stop):
    while not stop.is_set():
        try:
            conn, _ = listener.accept()
        except TimeoutError:
            continue
        except OSError:
            return
        with conn:
            try:
                conn.settimeout(1)
                data = conn.recv(64)
                if data:
                    conn.sendall(data)
            except OSError:
                pass


def ping(port):
    nonce = secrets.token_bytes(16)
    with socket.create_connection(("127.0.0.1", port), timeout=2) as conn:
        conn.settimeout(2)
        conn.sendall(nonce)
        data = bytearray()
        while len(data) < len(nonce):
            part = conn.recv(len(nonce)-len(data))
            if not part:
                raise AssertionError("short marker")
            data.extend(part)
        if bytes(data) != nonce:
            raise AssertionError("wrong marker")


def denied(port):
    # A timeout or broken echo is not proof of a WFP block.
    try:
        ping(port)
    except OSError as exc:
        if getattr(exc, "winerror", None) != 10013:
            raise AssertionError(f"expected WSAEACCES, got {exc!r}") from exc
    else:
        raise AssertionError("TCP traffic escaped persistent fence")


def run(exe, report_path):
    report = {"scope": "one random high loopback TCP port", "baseline": False,
              "persistent_block": False, "active_permit": False, "forced_owner_exit": False,
              "block_after_crash": False, "replacement_permit": False,
              "block_after_orderly_exit": False, "cleaned": False, "baseline_restored": False,
              "vpn_fail_closed_verified": False, "passed": False, "error": None}
    owner = None
    stop = threading.Event()
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.listen(8)
        listener.settimeout(.2)
        thread = threading.Thread(target=server_loop, args=(listener, stop), daemon=True)
        thread.start()
        args = scope_args(port)

        def command(mode):
            p = subprocess.run([exe, mode, *args], capture_output=True, text=True, timeout=15)
            print(mode, p.stdout.strip(), p.stderr.strip(), flush=True)
            if p.returncode:
                raise RuntimeError(f"{mode} failed: {p.returncode}")
            return p.stdout.strip()

        def state(expected):
            actual = command("inspect")
            if actual != "STATE " + expected:
                raise AssertionError(f"unexpected filter state: {actual}")

        def permit():
            nonlocal owner
            owner = subprocess.Popen([exe, "permit", *args], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            ready = queue.Queue()
            threading.Thread(target=lambda: ready.put(owner.stdout.readline().strip()), daemon=True).start()
            if ready.get(timeout=15) != "READY":
                raise RuntimeError("dynamic permission failed to initialize")
            state("1 1 1")

        def end_owner(crash):
            nonlocal owner
            if owner is None:
                return
            if crash:
                owner.kill()
            elif owner.poll() is None:
                owner.stdin.write("stop\n")
                owner.stdin.flush()
            code = owner.wait(timeout=10)
            if crash and code == 0:
                raise AssertionError("owner did not crash")
            if not crash and code != 0:
                raise AssertionError("owner did not exit cleanly")
            owner = None

        def wait_revoked():
            deadline = time.monotonic()+10
            while time.monotonic() < deadline:
                value = command("inspect")
                if value == "STATE 1 1 0":
                    return
                if value != "STATE 1 1 1":
                    raise AssertionError("persistent fence disappeared")
                time.sleep(.2)
            raise TimeoutError("dynamic permit remained after owner exit")

        try:
            state("0 0 0")
            ping(port)
            report["baseline"] = True
            command("install")
            state("1 1 0")
            denied(port)
            report["persistent_block"] = True
            permit()
            ping(port)
            report["active_permit"] = True
            end_owner(True)
            report["forced_owner_exit"] = True
            wait_revoked()
            for _ in range(5):
                denied(port)
            report["block_after_crash"] = True
            permit()
            ping(port)
            report["replacement_permit"] = True
            end_owner(False)
            wait_revoked()
            denied(port)
            report["block_after_orderly_exit"] = True
        except Exception as exc:
            report["error"] = repr(exc)
        finally:
            try:
                if owner is not None and owner.poll() is None:
                    owner.kill()
                    owner.wait(timeout=10)
                deadline = time.monotonic()+10
                while command("inspect") == "STATE 1 1 1":
                    if time.monotonic() >= deadline:
                        raise TimeoutError("permission cleanup deadline")
                    time.sleep(.2)
                command("remove")
                state("0 0 0")
                report["cleaned"] = True
                ping(port)
                report["baseline_restored"] = True
            except Exception as exc:
                report["error"] = (report["error"] or "") + "; cleanup: " + repr(exc)
            stop.set()
            thread.join(2)
            report["passed"] = report["error"] is None and all(report[k] for k in (
                "baseline", "persistent_block", "active_permit", "forced_owner_exit",
                "block_after_crash", "replacement_permit", "block_after_orderly_exit",
                "cleaned", "baseline_restored"))
            Path(report_path).write_text(json.dumps(report, indent=2), encoding="utf-8")
            print(json.dumps(report, indent=2), flush=True)
    return 0 if report["passed"] else 1


def self_test():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(.2)
        stop = threading.Event()
        thread = threading.Thread(target=server_loop, args=(listener, stop), daemon=True)
        thread.start()
        try:
            ping(listener.getsockname()[1])
            args = scope_args(listener.getsockname()[1])
            assert len(set(args[:3])) == 3
            assert all(uuid.UUID(v) for v in args[:3])
            try:
                denied(listener.getsockname()[1])
            except AssertionError as exc:
                assert "escaped" in str(exc)
            else:
                raise AssertionError("allowed traffic falsely passed block assertion")
        finally:
            stop.set()
            thread.join(2)
    print("Loopback payload and negative assertion preflight PASS")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif (len(sys.argv) == 3 and os.environ.get("GITHUB_ACTIONS") == "true"
          and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
          and os.environ.get("RUNNER_OS") == "Windows"
          and os.environ.get("GITHUB_REPOSITORY") == "SergPoletaev/AmneziaVPN-Enhanced"):
        sys.exit(run(str(Path(sys.argv[1]).resolve()), sys.argv[2]))
    else:
        raise SystemExit("Disposable hosted Windows only")
