"""Optimize bulk site list operations after the pinned Stage 1 or Stage 2 integration."""
from pathlib import Path
import re
import subprocess
import sys

CONTROLLER = "client/core/controllers/ipSplitTunnelingController.cpp"
REPO_CPP = "client/core/repositories/secureAppSettingsRepository.cpp"
REPO_H = "client/core/repositories/secureAppSettingsRepository.h"
TEST_CMAKE = "client/tests/CMakeLists.txt"
NEW = {
    "enhancedBulkSites.h": "client/core/utils/enhancedBulkSites.h",
    "testEnhancedBulkSites.cpp": "client/tests/enhancedBulk/testEnhancedBulkSites.cpp",
    "CMakeLists.txt": "client/tests/enhancedBulk/CMakeLists.txt",
}

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def replace(path, old, new):
    data = path.read_bytes().decode("utf-8")
    if data.count(old) != 1:
        raise RuntimeError("Unexpected source anchor: " + str(path))
    path.write_bytes(data.replace(old, new).encode("utf-8"))

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    controller = root / CONTROLLER
    data = controller.read_bytes().decode("utf-8")
    pattern = r"void IpSplitTunnelingController::addSites\(const QMap<QString, QStringList> &sites, bool replaceExisting\)\n\{.*?\n\}\n"
    matches = list(re.finditer(pattern, data, re.S))
    if len(matches) != 1:
        raise RuntimeError("Unexpected bulk controller function")
    old = matches[0].group()
    for marker in ("m_sites.clear()", "m_sites[i].first == hostname", "removeAllVpnSites", "addVpnSites"):
        if marker not in old:
            raise RuntimeError("Bulk function changed: " + marker)
    replace(controller, old, '''void IpSplitTunnelingController::addSites(const QMap<QString, QStringList> &sites, bool replaceExisting)
{
    enhanced::mergeSiteRows(m_sites, sites, replaceExisting);
    m_appSettingsRepository->addVpnSites(m_currentRouteMode, sites, replaceExisting);
}
''')
    replace(controller, '#include "ipSplitTunnelingController.h"\n', '#include "ipSplitTunnelingController.h"\n#include "core/utils/enhancedBulkSites.h"\n')
    replace(root / REPO_H,
        'void addVpnSites(RouteMode mode, const QMap<QString, QStringList> &sites);',
        'void addVpnSites(RouteMode mode, const QMap<QString, QStringList> &sites, bool replaceExisting = false);')
    replace(root / REPO_CPP,
        'void SecureAppSettingsRepository::addVpnSites(RouteMode mode, const QMap<QString, QStringList> &sites)\n{\n    QVariantMap allSites = vpnSites(mode);',
        'void SecureAppSettingsRepository::addVpnSites(RouteMode mode, const QMap<QString, QStringList> &sites, bool replaceExisting)\n{\n    QVariantMap allSites = replaceExisting ? QVariantMap() : vpnSites(mode);')
    test_cmake = root / TEST_CMAKE
    with test_cmake.open("ab") as output:
        output.write(b"\nadd_subdirectory(enhancedBulk)\n")
    for src, dst in NEW.items():
        path = root / dst
        if path.exists():
            raise RuntimeError("Unexpected existing path: " + dst)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(Path(__file__).with_name(src).read_bytes().replace(b"\r\n", b"\n"))
    expected = {CONTROLLER, REPO_CPP, REPO_H, TEST_CMAKE, *NEW.values()}
    git(root, "add", "--", *sorted(expected))
    if set(git(root, "diff", "--cached", "--name-only").splitlines()) != expected:
        raise RuntimeError("Bulk change scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: index bulk site merges and replace in one settings write")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Bulk candidate not clean")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: integrate.py CANDIDATE")
    main(Path(sys.argv[1]).resolve())
