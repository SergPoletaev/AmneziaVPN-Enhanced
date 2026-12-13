"""Disposable local echo for verifying the integrated crash fence."""
import os
from pathlib import Path
import runpy
import socket
import sys
import threading

stage36=runpy.run_path(str(Path(__file__).resolve().parents[1]/"stage36/test_fence.py"))
if sys.argv[1:]==["--self-test"]:
    stage36["self_test"]()
    raise SystemExit(0)
if (os.environ.get("GITHUB_ACTIONS")!="true" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted"
        or os.environ.get("RUNNER_OS")!="Windows" or os.environ.get("GITHUB_REPOSITORY")!="SergPoletaev/AmneziaVPN-Enhanced"):
    raise SystemExit("Disposable hosted runner only")
if len(sys.argv)!=3:
    raise SystemExit("Invalid arguments")
mode,value=sys.argv[1:]
if mode=="serve":
    with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as server:
        server.bind(("127.0.0.1",0));server.listen();server.settimeout(.2)
        path=Path(value)
        temp=path.with_suffix(".tmp")
        temp.write_text(str(server.getsockname()[1]),encoding="ascii");temp.replace(path)
        stage36["server_loop"](server,threading.Event())
elif mode=="ping":
    stage36["ping"](int(value))
elif mode=="deny":
    stage36["denied"](int(value))
else:
    raise SystemExit("Unknown mode")
