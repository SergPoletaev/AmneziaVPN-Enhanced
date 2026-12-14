"""Experimental domain engine integration; invoke only with a clean Stage 1 tree."""
from pathlib import Path
import subprocess
import json
import sys

FEATURE = "8b7ac179191fbc282664557bcf0b4fc89ea53b51"
PARENT = "da5e08667f9632c0fdaae99ef7a8bfc61eb995d2"
ROUTE_CPP = "client/platforms/windows/daemon/windowsroutemonitor.cpp"
ROUTE_H = "client/platforms/windows/daemon/windowsroutemonitor.h"
EXPECTED = set([
  "client/cmake/sources.cmake",
  "client/core/controllers/ipSplitTunnelingController.cpp",
  "client/core/controllers/ipSplitTunnelingController.h",
  "client/core/protocols/domainRoutingProtocol.cpp",
  "client/core/protocols/domainRoutingProtocol.h",
  "client/core/protocols/vpnProtocol.cpp",
  "client/core/repositories/secureAppSettingsRepository.cpp",
  "client/core/repositories/secureAppSettingsRepository.h",
  "client/core/utils/constants/configKeys.h",
  "client/core/utils/domainRouting.cpp",
  "client/core/utils/domainRouting.h",
  "client/core/utils/errorCodes.h",
  "client/core/utils/errorStrings.cpp",
  "client/daemon/daemon.cpp",
  "client/daemon/interfaceconfig.cpp",
  "client/daemon/interfaceconfig.h",
  "client/mozilla/localsocketcontroller.cpp",
  "client/platforms/windows/daemon/windowsdaemon.cpp",
  "client/platforms/windows/daemon/windowsfirewall.cpp",
  "client/platforms/windows/daemon/windowsfirewall.h",
  "client/platforms/windows/daemon/windowsroutemonitor.cpp",
  "client/platforms/windows/daemon/windowsroutemonitor.h",
  "client/platforms/windows/daemon/wireguardutilswindows.cpp",
  "client/platforms/windows/daemon/wireguardutilswindows.h",
  "client/tests/CMakeLists.txt",
  "client/tests/domainRouting/CMakeLists.txt",
  "client/tests/domainRouting/testDomainRouteMonitor.cpp",
  "client/tests/domainRouting/testDomainRouting.cpp",
  "client/tests/domainRouting/testDomainRoutingOwnership.cpp",
  "client/tests/domainRouting/testDomainRoutingQml.cpp",
  "client/ui/controllers/ipSplitTunnelingUiController.cpp",
  "client/ui/controllers/ipSplitTunnelingUiController.h",
  "client/ui/qml/Pages2/PageSettingsSplitTunneling.qml",
  "client/vpnConnection.cpp",
  "ipc/ipc_interface.rep",
  "ipc/ipcserver.cpp",
  "ipc/ipcserver.h",
  "service/server/killswitch.cpp",
  "service/server/xray.cpp",
  "service/server/xray.h"
])

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def require(condition, message):
    if not condition:
        raise RuntimeError(message)

def replace_exact(text, old, new, count=1):
    require(text.count(old) == count, "Unexpected anchor count: " + old)
    return text.replace(old, new)

def adapt_monitor(root):
    # PR 3030 changed updateInterfaceMetrics() to return bool and added
    # debouncing. Preserve those changes, adapting only the overlay exclusion.
    path = root / ROUTE_CPP
    text = path.read_bytes().decode("utf-8")
    text = replace_exact(text,
        "WindowsRouteMonitor::WindowsRouteMonitor(quint64 luid, QObject* parent)\n    : QObject(parent), m_luid(luid) {",
        "WindowsRouteMonitor::WindowsRouteMonitor(quint64 luid, QObject* parent,\n                                       const QString& ignoredInterfaceName)\n    : QObject(parent), m_luid(luid), m_ignoredInterfaceName(ignoredInterfaceName) {")
    text = replace_exact(text, "bool WindowsRouteMonitor::updateInterfaceMetrics(int family) {\n",
        """bool WindowsRouteMonitor::updateInterfaceMetrics(int family) {
  NET_LUID ignoredLuid = {};
  m_ignoredLuid = 0;
  if (!m_ignoredInterfaceName.isEmpty() &&
      ConvertInterfaceAliasToLuid(
          reinterpret_cast<const wchar_t*>(m_ignoredInterfaceName.utf16()),
          &ignoredLuid) == NO_ERROR) {
    m_ignoredLuid = ignoredLuid.Value;
  }

""")
    text = replace_exact(text, "if (row->InterfaceLuid.Value == m_luid) {",
        "if (row->InterfaceLuid.Value == m_luid ||\n        row->InterfaceLuid.Value == m_ignoredLuid) {", 3)
    path.write_bytes(text.encode("utf-8"))
    path = root / ROUTE_H
    text = path.read_bytes().decode("utf-8")
    text = replace_exact(text, "  WindowsRouteMonitor(quint64 luid, QObject* parent);",
        "  WindowsRouteMonitor(quint64 luid, QObject* parent,\n                      const QString& ignoredInterfaceName = QString());")
    text = replace_exact(text, "  const quint64 m_luid = 0;",
        "  const quint64 m_luid = 0;\n  const QString m_ignoredInterfaceName;\n  quint64 m_ignoredLuid = 0;")
    path.write_bytes(text.encode("utf-8"))
    git(root, "add", "--", ROUTE_CPP, ROUTE_H)

def integrate(root, report):
    require(git(root, "status", "--porcelain") == "", "Stage 1 tree not clean")
    before = git(root, "rev-parse", "HEAD")
    # Fetch the reviewed immutable commit, not the moving PR head.
    # If GitHub no longer serves the object, fail closed; never substitute
    # a newer revision without review. The parent and exact file scope
    # checks below remain mandatory.
    ref = "refs/remotes/origin/pinned-pr-3383"
    git(root, "fetch", "--no-tags", "origin", FEATURE + ":" + ref)
    require(git(root, "rev-parse", ref) == FEATURE, "Pinned PR 3383 commit mismatch")
    require(git(root, "rev-parse", FEATURE + "^") == PARENT, "Feature parent changed")
    require(set(git(root, "diff", "--name-only", PARENT, FEATURE).splitlines()) == EXPECTED,
            "Feature changed-file set mismatch")
    # Do not replay the two prerequisite commits already applied in Stage 1.
    # The feature's route monitor hunks overlap #3030 and are ported explicitly.
    patch = root / ".git" / "domain-feature.patch"
    with patch.open("wb") as out:
        subprocess.run(["git", "diff", "--binary", PARENT, FEATURE, "--", ".",
                        ":(exclude)" + ROUTE_CPP, ":(exclude)" + ROUTE_H],
                       cwd=root, stdout=out, check=True)
    git(root, "apply", "--cached", "--3way", str(patch))
    git(root, "checkout-index", "--force", "--", *sorted(EXPECTED - {ROUTE_CPP, ROUTE_H}))
    adapt_monitor(root)
    require(set(git(root, "diff", "--cached", "--name-only").splitlines()) == EXPECTED,
            "Integrated feature scope mismatch")
    require(git(root, "diff", "--name-only") == "", "Index/worktree mismatch")
    git(root, "diff", "--cached", "--check")
    author = git(root, "show", "-s", "--format=%an <%ae>", FEATURE)
    git(root, "commit", "--author=" + author, "-m",
        "Integrate optional domain routing (PR 3383)\n\nAdapt overlay exclusions to PR 3030; original commit " + FEATURE)

    # Apply the previously prepared TLD validation/test patch.
    zone = Path(__file__).with_name("0001-domain-zone-parser.patch")
    patch.write_bytes(zone.read_bytes().replace(b"\r\n", b"\n"))
    git(root, "apply", "--cached", "--check", str(patch))
    git(root, "apply", "--cached", str(patch))
    zone_paths = {"client/core/utils/domainRouting.cpp", "client/tests/domainRouting/testDomainRouting.cpp"}
    require(set(git(root, "diff", "--cached", "--name-only").splitlines()) == zone_paths, "TLD patch scope mismatch")
    git(root, "checkout-index", "--force", "--", *sorted(zone_paths))
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: allow TLD wildcard rules and regression tests")
    for word in ("WcmServiceSuspender", "NtSuspendProcess", "NtResumeProcess", "SE_DEBUG_NAME"):
        require(word not in (root / "client/platforms/windows/daemon/wireguardutilswindows.cpp").read_text(encoding="utf-8"),
                "System process suspension reintroduced")
    require(git(root, "status", "--porcelain") == "", "Domain candidate tree not clean")
    git(root, "diff", "--check", before, "HEAD")
    with (report / "domain-feature.patch").open("wb") as out:
        subprocess.run(["git", "diff", "--binary", before, "HEAD"], cwd=root, stdout=out, check=True)
    record = {"stage1": before, "feature": FEATURE, "candidate": git(root, "rev-parse", "HEAD"),
              "files": sorted(EXPECTED), "compiled": False, "premium_verified": False,
              "runtime_verified": False, "release_approved": False}
    (report / "domain-integration.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(record, indent=2))

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: integrate.py CANDIDATE REPORT")
    integrate(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
