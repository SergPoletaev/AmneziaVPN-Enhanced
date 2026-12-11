"""Verify public production settings embedded in upstream 5.1.1.10; no subscriber data."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
from urllib.parse import urlsplit

PROFILE = Path(__file__).with_name("production-public-profile.json")
PROFILE_SHA = "dc033dc006224b516371773929c4fb5d67c8a826a9e308ae38036084ed1591a8"
SPKI_SHA = "366c5a9a012aaecd10c4abdc0d63c42ee081dbb24dea1226efa8c738ba9abff5"

def verify(p):
    encoded = json.dumps(p, sort_keys=True, separators=(",", ":")).encode("ascii")
    if hashlib.sha256(encoded).hexdigest() != PROFILE_SHA:
        raise ValueError("Public profile fingerprint mismatch")
    if set(p) != {"schema", "source_exe_sha256", "public_key_b64", "primary", "fallback"} or p["schema"] != 1:
        raise ValueError("Unexpected profile shape")
    pem = base64.b64decode(p["public_key_b64"], validate=True)
    lines = pem.splitlines()
    if lines[0] != b"-----BEGIN PUBLIC KEY-----" or lines[-1] != b"-----END PUBLIC KEY-----":
        raise ValueError("Expected public SPKI PEM")
    der = base64.b64decode(b"".join(lines[1:-1]), validate=True)
    if hashlib.sha256(der).hexdigest() != SPKI_SHA:
        raise ValueError("Public key fingerprint mismatch")
    if len(p["primary"]) != 4 or len(p["fallback"]) != 3:
        raise ValueError("Incorrect storage counts")
    urls = p["primary"] + p["fallback"]
    if len(set(urls)) != 7:
        raise ValueError("Duplicate storage")
    for url in urls:
        u = urlsplit(url)
        if u.scheme != "https" or not u.hostname or u.username or u.password or u.query or u.fragment or not u.path.endswith("/") or any(c.isspace() for c in url):
            raise ValueError("Invalid storage URL")
    return {"PROD_AGW_PUBLIC_KEY_B64": p["public_key_b64"],
            "PROD_S3_ENDPOINT": ", ".join(p["primary"]),
            "FALLBACK_S3_ENDPOINT": ", ".join(p["fallback"])}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--github-env", type=Path)
    args = parser.parse_args()
    p = json.loads(PROFILE.read_text(encoding="utf-8"))
    values = verify(p)
    if args.github_env:
        with args.github_env.open("a", encoding="utf-8", newline="\n") as f:
            for name, value in values.items():
                f.write(name + "=" + value + "\n")
    print("Public profile verified: RSA SPKI fingerprint, 4 primary and 3 fallback storages; no live network test.")

if __name__ == "__main__":
    main()
