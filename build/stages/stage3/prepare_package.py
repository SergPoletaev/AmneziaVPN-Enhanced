"""Prepare a clean-VM-only IFW installer; never change client identity or credentials."""
from pathlib import Path
import subprocess
import sys

PATH = "deploy/installer/qif/controlscript.js"
ANCHOR = '''    if (runningOnWindows()) {
        installer.setValue("AllUsers", "true");
    }

    if (installer.isInstaller()) {'''
REPLACEMENT = '''    if (runningOnWindows()) {
        installer.setValue("AllUsers", "true");
    }

    // Enhanced RC: retain the upstream service identity, so never coexist.
    // Fail closed if service detection itself fails.
    if (runningOnWindows() && installer.isInstaller()) {
        var root = installer.value("RootDir");
        var services = ["AmneziaVPN-service", "AmneziaWGTunnel$AmneziaVPN"];
        var blocked = appInstalled() ||
            installer.fileExists(root + "Program Files/AmneziaVPN/AmneziaVPN.exe") ||
            installer.fileExists(root + "Program Files (x86)/AmneziaVPN/AmneziaVPN.exe") ||
            appProcessIsRunning();
        var processQuery = installer.execute("tasklist.exe", ["/FI", "IMAGENAME eq AmneziaVPN.exe"]);
        if (Number(processQuery[1]) !== 0 || String(processQuery[0]).toLowerCase().indexOf("amneziavpn.exe") !== -1) {
            blocked = true;
        }
        for (var j = 0; j < services.length; ++j) {
            var query = installer.execute("sc.exe", ["query", services[j]]);
            if (Number(query[1]) !== 1060) {
                blocked = true;
            }
        }
        if (blocked) {
            QMessageBox.warning("enhanced.blocked", "Enhanced RC4 - installation blocked",
                "An Amnezia installation/service exists or could not be ruled out. Use a clean disposable Windows VM. Existing installation will not be removed.",
                QMessageBox.Ok);
            installer.setCanceled();
            return;
        }
        if (QMessageBox.Ok !== QMessageBox.warning("enhanced.vm", "Enhanced RC4 - TEST VM ONLY",
            "Unsigned experimental build. Production Premium configuration is absent. Install only in a clean disposable Windows VM with a snapshot. Continue?",
            QMessageBox.Ok | QMessageBox.Cancel, QMessageBox.Cancel)) {
            installer.setCanceled();
            return;
        }
    }

    if (installer.isInstaller()) {'''

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate source tree is not clean")
    path = root / PATH
    old = path.read_bytes().decode("utf-8")
    if old.count(ANCHOR) != 1:
        raise RuntimeError("Unexpected installer source")
    path.write_bytes(old.replace(ANCHOR, REPLACEMENT).replace("installer.setCancelled();", "installer.setCanceled();").encode("utf-8"))
    git(root, "add", "--", PATH)
    if git(root, "diff", "--cached", "--name-only") != PATH:
        raise RuntimeError("Installer guard scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: block test installer on existing Amnezia systems")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Installer candidate not clean")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: prepare_package.py CANDIDATE")
    main(Path(sys.argv[1]).resolve())
