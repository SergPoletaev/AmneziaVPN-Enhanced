"""Prepare the exact upstream Windows bindings in a disposable directory."""
from pathlib import Path
import hashlib
import shutil
import subprocess
import sys
import zipfile

root=Path(__file__).resolve().parent
archive=Path(sys.argv[1])
dest=Path(sys.argv[2])
core=Path(sys.argv[3])
expected="60e4eeceb0ec0332f37cb5e4f653149dc9034c4eeb8bee9947f3126f098287ad"
if hashlib.sha256(archive.read_bytes()).hexdigest()!=expected:
    raise SystemExit("Bindings archive hash mismatch")
if dest.exists():
    raise SystemExit("Disposable bindings destination already exists")
dest.mkdir()
with zipfile.ZipFile(archive) as z:
    for item in z.infolist():
        parts=Path(item.filename).parts
        if not parts or parts[0]!="amnezia-xray-bindings-1.5.0" or ".." in parts or Path(item.filename).is_absolute():
            raise SystemExit("Unexpected upstream archive layout")
        if len(parts)==1: continue
        target=dest.joinpath(*parts[1:])
        if item.is_dir(): target.mkdir(parents=True,exist_ok=True)
        else:
            target.parent.mkdir(parents=True,exist_ok=True)
            with z.open(item) as src,target.open("wb") as out: shutil.copyfileobj(src,out)
mod=(dest/"go.mod").read_text(encoding="utf-8")
if not mod.startswith("module xray_binding\n") or "github.com/amnezia-vpn/amnezia-xray-core v1.260728.0" not in mod:
    raise SystemExit("Unexpected bindings module identity")
shutil.copyfile(root/"domain-profile-export.go",dest/"vopren_domain_windows.go")
(dest/"voprenprofile").mkdir()
shutil.copyfile(root/"runtime/profile/compiler.go",dest/"voprenprofile/compiler.go")
subprocess.run(["go","mod","edit",f"-replace=github.com/xtls/xray-core={core.resolve().as_posix()}"],cwd=dest,check=True)
print("Prepared pinned desktop bindings with experimental profile preflight export")
