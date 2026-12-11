"""Stage 9: fail closed before IFW operations, and use ownership-scoped service actions."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
CONTROL = "deploy/installer/qif/controlscript.js"
COMPONENT = "deploy/installer/qif/componentscript.js"
POST_INSTALL = "deploy/data/windows/post_install.cmd"
POST_UNINSTALL = "deploy/data/windows/post_uninstall.cmd"

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def replace(data, old, new):
    if data.count(old) != 1:
        raise RuntimeError("Unexpected upstream anchor: " + old[:100])
    return data.replace(old, new)

def read(root, name):
    return (root / name).read_bytes().decode("utf-8").replace("\r\n", "\n")

def write(root, name, data):
    (root / name).write_bytes(data.encode("utf-8"))

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    shared = read(ROOT, "preflight.js")
    control = read(root, CONTROL)
    # Replace the entire Stage 3 Windows guard. An explicit, deliberate
    # exception ends script evaluation before any installer operations.
    start = control.index("    // Enhanced RC: retain the upstream service identity")
    end = control.index("    if (installer.isInstaller()) {", start)
    control = control[:start] + '''    if (runningOnWindows() && installer.isInstaller()) {
        enhancedPreflight(true);
        if (QMessageBox.Ok !== QMessageBox.warning("enhanced.vm", "Enhanced RC5 - TEST VM ONLY",
            "Unsigned experimental build. Use only a clean disposable Windows VM. Continue?",
            QMessageBox.Ok | QMessageBox.Cancel, QMessageBox.Cancel)) {
            throw new Error("ENHANCED_PREFLIGHT_BLOCKED: user declined");
        }
    }

''' + control[end:]
    # The legacy automatic removal branch must never run for this Windows RC.
    control = replace(control, "        if (appInstalled()) {\n            if (QMessageBox.Ok",
                      "        if (runningOnWindows() && appInstalled()) {\n            throw new Error(\"ENHANCED_PREFLIGHT_BLOCKED: existing installation detected again\");\n        }\n        if (!runningOnWindows() && appInstalled()) {\n            if (QMessageBox.Ok")
    write(root, CONTROL, shared + "\n" + control)

    component = read(root, COMPONENT)
    component = replace(component, "    component.createOperations();\n\n    if (runningOnWindows()) {",
                        '''    if (runningOnWindows()) {
        enhancedPreflight(false);
    }
    component.createOperations();

    if (runningOnWindows()) {''')
    start = component.index('        component.addElevatedOperation("Execute",\n                                       ["sc", "create"')
    end = component.index("    } else if (runningOnMacOS())", start)
    component = component[:start] + '''        component.addElevatedOperation("Execute",
            "cmd.exe", "/d", "/c", pu_path + "post_install.cmd",
            "UNDOEXECUTE", "cmd.exe", "/d", "/c", pu_path + "post_uninstall.cmd");
''' + component[end:]
    write(root, COMPONENT, shared + "\n" + component)
    write(root, POST_INSTALL, read(ROOT, "post_install.cmd"))
    write(root, POST_UNINSTALL, read(ROOT, "post_uninstall.cmd"))
    expected = {CONTROL, COMPONENT, POST_INSTALL, POST_UNINSTALL}
    git(root, "add", "--", *sorted(expected))
    if set(git(root, "diff", "--cached", "--name-only").splitlines()) != expected:
        raise RuntimeError("Installer hardening scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: preflight before operations and ownership-scoped rollback")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate not clean")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
