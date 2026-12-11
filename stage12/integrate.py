"""Add an isolated real-repository backup regression and a CI-only live RPC probe."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
TEST = "client/tests/testBackupExportImport.cpp"
CMAKE = "client/tests/CMakeLists.txt"
PROBE = "client/tests/enhancedLiveRoutes.cpp"

def git(root, *args):
    proc = subprocess.run(["git", *args], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = proc.stdout.decode("utf-8", errors="replace").strip()
    if proc.returncode:
        print(output, file=sys.stderr, flush=True)
        raise RuntimeError(f"git {' '.join(args)} exited {proc.returncode}")
    return output

def replace(path, old, new):
    data = path.read_bytes().decode("utf-8")
    if data.count(old) != 1:
        raise RuntimeError("Unexpected anchor: " + str(path) + " " + old)
    path.write_bytes(data.replace(old, new).encode("utf-8"))

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    replace(root / TEST, '#include "secureQSettings.h"', '#include "secureQSettings.h"\n#include "core/repositories/secureAppSettingsRepository.h"')
    replace(root / TEST, '    void testBackupExportImport() {', '''    void enhancedManagedRoundtrip() {
        const auto mode = amnezia::RouteMode::VpnAllExceptSites;
        auto *repo = m_coreController->m_appSettingsRepository;
        QVERIFY(repo);
        repo->addVpnSite(mode, "manual.example", {});
        repo->setRuManagedState({{"profile", 1}, {"rules", QStringList{"5.1.0.0/16", "5.2.0.0/16"}},
                                 {"blocked", QStringList{"5.2.0.0/16"}}, {"automatic", false}});
        const auto backup = repo->backupAppConfig();
        const auto saved = QJsonDocument::fromJson(backup).object();
        QVERIFY(saved.contains("Conf/enhancedRuManaged"));
        QVERIFY(saved.contains("Conf/ExceptSites"));
        m_settings->clearSettings();
        QVERIFY(repo->restoreAppConfig(backup));
        QVERIFY(repo->manualVpnSites(mode).contains("manual.example"));
        QCOMPARE(repo->ruManagedState().value("profile").toInt(), 1);
#ifdef Q_OS_WIN
        const auto effective = repo->vpnSites(mode);
        QVERIFY(effective.contains("5.1.0.0/16"));
        QVERIFY(!effective.contains("5.2.0.0/16"));
        QVERIFY(effective.contains("manual.example"));
#endif
        QVERIFY(!repo->restoreAppConfig("invalid JSON"));
        QVERIFY(!repo->ruManagedState().isEmpty());
        const auto legacy = QByteArray(R"({"Conf/ExceptSites":{"legacy.example":[]}})");
        QVERIFY(repo->restoreAppConfig(legacy));
        QVERIFY(repo->ruManagedState().isEmpty());
        QVERIFY(repo->manualVpnSites(mode).contains("legacy.example"));
    }

    void testBackupExportImport() {''')
    replace(root / CMAKE, 'amnezia_copy_runtime_dlls()\n', '''if(WIN32)
    add_executable(enhanced_live_routes enhancedLiveRoutes.cpp)
    target_link_libraries(enhanced_live_routes PRIVATE test_common)
endif()

amnezia_copy_runtime_dlls()
''')
    # The outer checkout can contain CRLF on Windows even though the prepared
    # upstream repo uses core.autocrlf=false. Normalize imported source bytes.
    probe = (ROOT / "enhancedLiveRoutes.cpp").read_bytes().replace(b"\r\n", b"\n")
    if b"\r" in probe:
        raise RuntimeError("Unexpected bare CR in live-route probe")
    (root / PROBE).write_bytes(probe)
    expected = {TEST, CMAKE, PROBE}
    git(root, "add", "--", *sorted(expected))
    if set(git(root, "diff", "--cached", "--name-only").splitlines()) != expected:
        raise RuntimeError("Unexpected validation scope")
    git(root, "diff", "--cached", "--check")
    print("Stage 12 staged whitespace check passed", flush=True)
    git(root, "commit", "-m", "Enhanced: real settings roundtrip and disposable live route RPC probe")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
