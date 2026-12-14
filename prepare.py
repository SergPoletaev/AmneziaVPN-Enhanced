"""Prepare a pinned, untested candidate; never install or modify Windows networking."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

def git(cwd, *args):
    p = subprocess.run(["git", *args], cwd=cwd, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return p.stdout.decode("utf-8", errors="strict").strip()

def verify(actual, expected, label):
    if actual != expected:
        raise RuntimeError(f"{label}: expected {expected!r}, got {actual!r}")

def prepare(dest, report, m):
    if dest.exists() or report.exists():
        raise RuntimeError("Destination and report must not exist.")
    dest.mkdir(parents=True)
    git(dest, "init")
    git(dest, "config", "user.name", "Enhanced source integration")
    git(dest, "config", "user.email", "integration@invalid.example")
    git(dest, "config", "commit.gpgsign", "false")
    git(dest, "config", "core.autocrlf", "false")
    git(dest, "config", "core.longpaths", "true")
    git(dest, "remote", "add", "origin", m["upstream"])
    tag = "refs/tags/" + m["tag"]
    git(dest, "fetch", "--no-tags", "origin", tag + ":" + tag)
    verify(git(dest, "rev-parse", tag + "^{commit}"), m["base"], "base commit")
    git(dest, "checkout", "-b", "enhanced-candidate", m["base"])
    applied = []
    for patch in m["patches"]:
        n = patch["pr"]
        ref = f"refs/remotes/origin/pinned-pr-{n}"
        # Fetch only the exact reviewed revision. A changed upstream PR
        # branch is not a dependency update. Missing objects fail closed.
        git(dest, "fetch", "--no-tags", "origin", patch["commits"][-1] + ":" + ref)
        verify(git(dest, "rev-parse", ref), patch["commits"][-1], f"PR {n} pinned commit")
        before = git(dest, "rev-parse", "HEAD")
        for sha in patch["commits"]:
            verify(git(dest, "rev-parse", sha + "^{commit}"), sha, "commit")
            try:
                git(dest, "cherry-pick", "-x", sha)
            except subprocess.CalledProcessError:
                git(dest, "cherry-pick", "--abort")
                raise
        touched = set(git(dest, "diff", "--name-only", before, "HEAD").splitlines())
        verify(touched, set(patch["files"]), f"PR {n} changed files")
        applied.append({"pr": n, "head": git(dest, "rev-parse", "HEAD"), "files": sorted(touched)})
    # Project-owned safety change: remove suspension of the Windows service
    # process; retain the batch installation and rollback implementation.
    local_patch = Path(__file__).resolve().parent / "patches/0001-no-wcm-suspension.patch"
    target = "client/platforms/windows/daemon/wireguardutilswindows.cpp"
    # The controlling checkout on Windows can convert patch files to CRLF.
    # Canonicalize patch bytes explicitly and apply to the Git index, not
    # platform-dependent worktree bytes. No whitespace fuzz is allowed.
    normalized = dest / ".git" / "enhanced-local.patch"
    normalized.write_bytes(local_patch.read_bytes().replace(b"\r\n", b"\n"))
    git(dest, "apply", "--cached", "--check", str(normalized))
    git(dest, "apply", "--cached", str(normalized))
    verify(git(dest, "diff", "--cached", "--name-only"), target, "local safety patch scope")
    git(dest, "checkout-index", "--force", "--", target)
    verify(git(dest, "diff", "--name-only"), "", "index/worktree agreement")
    source = (dest / target).read_text(encoding="utf-8")
    for forbidden in ("WcmServiceSuspender", "NtSuspendProcess", "NtResumeProcess", "SE_DEBUG_NAME", "PROCESS_SUSPEND_RESUME"):
        if forbidden in source:
            raise RuntimeError(f"Unsafe process suspension code remains: {forbidden}")
    if "return m_routeMonitor->addExclusionRoutes(prefixes);" not in source:
        raise RuntimeError("Batch route install missing")
    git(dest, "commit", "-m", "Enhanced: never suspend Windows Connection Manager process")
    applied.append({"local_patch": local_patch.name, "head": git(dest, "rev-parse", "HEAD"), "files": [target]})
    # Keep the upstream OpenVPN version and source checksum. Register a
    # recipe-owned patch for the two upstream C type corrections.
    openvpn_patch = Path(__file__).resolve().parent / "patches/0002-openvpn-2.7-msvc.patch"
    normalized.write_bytes(openvpn_patch.read_bytes().replace(b"\r\n", b"\n"))
    git(dest, "apply", "--cached", "--check", str(normalized))
    git(dest, "apply", "--cached", str(normalized))
    openvpn_files = {
        "recipes/openvpn/conandata.yml",
        "recipes/openvpn/patches/0003-msvc-bool-and-extra-certs.patch",
    }
    verify(set(git(dest, "diff", "--cached", "--name-only").splitlines()), openvpn_files, "OpenVPN recipe patch scope")
    git(dest, "checkout-index", "--force", "--", *sorted(openvpn_files))
    verify(git(dest, "diff", "--name-only"), "", "OpenVPN index/worktree agreement")
    git(dest, "commit", "-m", "Enhanced: backport OpenVPN 2.7.0 type fixes")
    applied.append({"local_patch": openvpn_patch.name, "head": git(dest, "rev-parse", "HEAD"), "files": sorted(openvpn_files)})
    git(dest, "diff", "--check", m["base"], "HEAD")
    verify(git(dest, "status", "--porcelain"), "", "clean worktree")
    report.mkdir(parents=True)
    with (report / "candidate.patch").open("wb") as f:
        subprocess.run(["git", "diff", "--binary", m["base"], "HEAD"], cwd=dest, stdout=f, check=True)
    (report / "integration.json").write_text(json.dumps({"base": m["base"], "candidate": git(dest, "rev-parse", "HEAD"), "applied": applied, "compiled": False, "windows_runtime_tested": False, "premium_verified": False, "release_approved": False}, indent=2) + "\n", encoding="utf-8")
    print("Source candidate prepared. Not approved for installation.")

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--dest", required=True, type=Path)
    p.add_argument("--report", required=True, type=Path)
    a = p.parse_args()
    m = json.loads(Path(__file__).with_name("manifest.json").read_text(encoding="utf-8"))
    try:
        prepare(a.dest.resolve(), a.report.resolve(), m)
    except subprocess.CalledProcessError as e:
        print(e.stderr.decode("utf-8", errors="replace") if e.stderr else str(e), file=sys.stderr)
        return 1
    except Exception as e:
        print(f"Preparation stopped: {e}", file=sys.stderr)
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
