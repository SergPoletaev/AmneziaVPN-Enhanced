"""RC15 controlled pilot: retain AWG overlay and ordinary protocols; remove
experimental service-owned native VLESS and durable WFP implementation.

Apply only after the complete RC14 integration. No upstream identity changes.
The existing clean-install/ownership checks remain mandatory.
"""
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
REPO = HERE.parent

def integrate(root):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
    if git("status", "--porcelain"):
        raise RuntimeError("RC15 overlay requires clean RC14 source")
    def read(name):
        return (root / name).read_text(encoding="utf-8")
    def write(name, data):
        (root / name).write_bytes(data.encode("utf-8"))
    def once(data, old, new):
        if data.count(old) != 1:
            raise RuntimeError("RC15 anchor mismatch: " + old[:100])
        return data.replace(old, new)
    def fragment(name):
        return (REPO / "stage33" / name).read_text(encoding="utf-8")

    service = "service/server/xray.cpp"
    source = read(service)
    source = once(source, '    #include "voprenDomainWfp.h"\n', "")
    source = once(source, fragment("service-preflight.inc.cpp"),
                  """// Pilot: the native VLESS service path is not available.
bool Xray::preflightDomainProfile(const QString &native, const QJsonObject &options) const
{
    Q_UNUSED(native)
    Q_UNUSED(options)
    return false;
}
""")
    source = once(source, fragment("service-lifecycle.inc.cpp"),
                  """// No environment variable, IPC request or profile enables the
// laboratory full-device persistent WFP fence in this pilot.
bool Xray::nativeDomainActive() const { return false; }

qint64 Xray::startDomain(const QString &native, const QJsonObject &options)
{
    Q_UNUSED(native)
    Q_UNUSED(options)
    qWarning() << "VoPreN: native VLESS domain mode is unavailable in RC15 Pilot";
    return 0;
}
bool Xray::domainHealthy() const { return false; }
bool Xray::stopDomain(bool releaseFence)
{
    Q_UNUSED(releaseFence)
    return true;
}
""")
    if any(marker in source for marker in (
        "VoprenDomainWfp", "labStore()", "prepareDomain(native",
        "guard.begin(", "VOPREN_RC13_LAB_ENABLE"
    )):
        raise RuntimeError("Unexpected remaining native WFP activation code")
    write(service, source)

    client = "client/core/protocols/xrayProtocol.cpp"
    # Fail explicitly rather than fall back to legacy routing and silently
    # reinterpret a user's selected VLESS dynamic domain policy.
    code = once(read(client), fragment("client-start.inc.cpp"), """
#ifdef Q_OS_WIN
    if (m_rawConfig.value("voprenNativeDomain").toBool()) {
        qWarning() << "VoPreN: native VLESS domain mode is unavailable in RC15 Pilot";
        return ErrorCode::DomainRoutingUnavailable;
    }
#endif
""")
    write(client, code)
    header = "service/server/voprenDomainWfp.h"
    (root / header).unlink()

    about = "client/ui/qml/Pages2/PageSettingsAbout.qml"
    data = read(about)
    if data.count("VoPreN 1.0.0 RC14") != 2:
        raise RuntimeError("RC15 About identity anchor")
    write(about, data.replace("VoPreN 1.0.0 RC14", "VoPreN 1.0.0 RC15 Pilot"))

    control = "deploy/installer/qif/controlscript.js"
    data = once(read(control), "RC14 - TEST VM ONLY", "RC15 - CONTROLLED PILOT")
    data = once(data, "Unsigned experimental build. Use only a clean disposable Windows VM. Continue?",
                "Unsigned controlled pilot. Clean installation only. Preserve the verified RC11 and official rollback installers offline before any trial. Do not continue on a working PC until the pilot gates have passed and you accept the local rollback plan. Native VLESS domain mode is unavailable. Continue?")
    write(control, data)

    expected = {service, client, header, about, control}
    git("add", "-A", "--", *sorted(expected))
    actual = set(git("diff", "--cached", "--name-only").splitlines())
    if actual != expected:
        raise RuntimeError("Unexpected RC15 patch scope: " + repr(actual))
    git("diff", "--cached", "--check")
    git("-c", "user.name=VoPreN integration", "-c",
        "user.email=integration@example.invalid", "commit",
        "-m", "RC15: controlled pilot without native VLESS persistent WFP path")
    if git("status", "--porcelain"):
        raise RuntimeError("RC15 source not clean")
    print("RC15 controlled pilot prepared; native VLESS service activation removed")

if __name__ == "__main__":
    integrate(Path(sys.argv[1]).resolve())
