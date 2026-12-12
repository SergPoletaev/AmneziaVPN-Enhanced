"""RC13 source integration batch A. Apply only to clean staged RC12 source.

Adds the native recipe and a read-only service-side profile preflight.
Does NOT activate the new routing mode. No package request is issued.
"""
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
RECIPE = "recipes/amnezia-xray-bindings/conanfile.py"
SERVICE = "service/server/xray.cpp"
HEADER = "service/server/xray.h"
IPC = "ipc/ipcserver.cpp"
IPC_H = "ipc/ipcserver.h"
REP = "ipc/ipc_interface.rep"

def integrate(root):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
    if git("status", "--porcelain"):
        raise RuntimeError("RC13 overlay requires clean source")
    changes = {}
    def read(p):
        return changes.get(p, (root / p).read_text(encoding="utf-8"))
    def replace(p, old, new):
        s = read(p)
        if s.count(old) != 1:
            raise RuntimeError(f"RC13 anchor mismatch: {p}: {old[:100]}")
        changes[p] = s.replace(old, new)
    replace(RECIPE, "import shlex\n", "import shlex\nimport hashlib\nimport json\nimport shutil\nimport stat\nimport subprocess\nimport sys\nimport tempfile\nfrom pathlib import Path\n")
    replace(RECIPE, '    version = "1.5.0"\n', '    version = "1.5.0"\n    exports_sources = "vopren/*"\n')
    replace(RECIPE, "    def build(self):\n        with chdir(self, self.source_folder):\n",
            (HERE / "recipe-build.inc.py.txt").read_text(encoding="utf-8")
            + "\n    def build(self):\n        with chdir(self, self.source_folder):\n            if self._is_windows:\n                self._prepare_vopren_core()\n")
    replace(SERVICE, "#include <QNetworkInterface>\n", "#include <QNetworkInterface>\n#include <QJsonDocument>\n#include <QJsonObject>\n#include <QJsonArray>\n#include <QHostAddress>\n#include <vector>\n")
    replace(SERVICE, "    #include <ws2tcpip.h>\n", "    #include <ws2tcpip.h>\n    #include <iphlpapi.h>\n    #include <netioapi.h>\n")
    replace(SERVICE, "bool Xray::startXray(const QString &cfg)\n", (HERE / "service-preflight.inc.cpp").read_text(encoding="utf-8") + "\n\nbool Xray::startXray(const QString &cfg)\n")
    replace(HEADER, "#include <QString>\n", "#include <QString>\n#include <QJsonObject>\n")
    replace(HEADER, "    qint64 currentToken() const;\n", "    qint64 currentToken() const;\n    bool preflightDomainProfile(const QString &native, const QJsonObject &options) const;\n")
    replace(REP, "    SLOT(qint64 xrayCurrentToken());\n", "    SLOT(qint64 xrayCurrentToken());\n    SLOT(bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options));\n")
    replace(IPC_H, "    virtual qint64 xrayCurrentToken() override;\n", "    virtual qint64 xrayCurrentToken() override;\n    bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options) override;\n")
    replace(IPC, "qint64 IpcServer::xrayStartExclusive(const QString &cfg)\n", """bool IpcServer::xrayPreflightDomainProfile(const QString &native, const QJsonObject &options)
{
    return Xray::getInstance().preflightDomainProfile(native, options);
}

qint64 IpcServer::xrayStartExclusive(const QString &cfg)
""")
    # Compile private WFP guard with service source in the coordinated build.
    # The guard remains inactive until the complete owner/rollback path is wired.
    changes["service/server/voprenDomainWfp.h"] = (HERE / "voprenDomainWfp.h").read_text(encoding="utf-8")
    replace(SERVICE, "    #include <netioapi.h>\n", "    #include <netioapi.h>\n    #include \"voprenDomainWfp.h\"\n")
    # Payload is copied into exported recipe sources so package recipe revision
    # and existing Conan cache key change with its actual contents.
    sources = {
        "patch-explicit-binding.py": "stage32/patch-explicit-binding.py",
        "patch-stable-fakedns.py": "stage32/patch-stable-fakedns.py",
        "patch-strict-fakedns.py": "stage32/patch-strict-fakedns.py",
        "stable-fakedns.go": "stage32/stable-fakedns.go",
        "domain-profile-export.go": "stage32/domain-profile-export.go",
        "compiler.go": "stage32/runtime/profile/compiler.go",
        "patch-callback-lifecycle.py": "stage33/patch-callback-lifecycle.py",
    }
    for name, source in sources.items():
        target = "recipes/amnezia-xray-bindings/vopren/" + name
        if (root / target).exists():
            raise RuntimeError("Unexpected existing RC13 payload")
        changes[target] = (REPO / source).read_text(encoding="utf-8")
    for p, s in changes.items():
        dest = root / p
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(s.encode("utf-8"))
    git("add", "--", *sorted(changes))
    git("diff", "--cached", "--check")
    git("-c", "user.name=VoPreN integration", "-c", "user.email=integration@example.invalid",
        "commit", "-m", "RC13: native Xray recipe and service-side domain profile preflight")
    print("RC13 source batch A prepared; domain mode is not active")

if __name__ == "__main__":
    integrate(Path(sys.argv[1]).resolve())
