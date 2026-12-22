#!/usr/bin/env python3
"""Build and sign a release on Linux. Needs Python, git and openssl. Publishes nothing.

tools/release.py --public-key KEY.pem     print the line for src/update-key.xml
tools/release.py KEY.pem OUTPUT_FOLDER    build the zip and its signature, print the publish command
Add --new-key when this release brings installed apps another key. Sign that release with the old one.
"""
import base64
import hashlib
import re
import shlex
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PACKAGED = ["src", "examples", "README.md", "CHANGELOG.md", "LICENSE"]


def run(*command, stdin=None):
    result = subprocess.run(command, cwd=ROOT, input=stdin, stdout=subprocess.PIPE)
    if result.returncode:
        sys.exit(f"{command[0]} {command[1]} failed")
    return result.stdout


def git(*arguments):
    return run("git", *arguments).decode().strip()


def modulus_of(public):
    """The number in src/update-key.xml, after checking that the app will accept the key."""
    found = re.fullmatch(r"<RSAKeyValue><Modulus>([A-Za-z0-9+/]+=*)</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>", public)
    modulus = base64.b64decode(found[1]) if found and len(found[1]) % 4 == 0 else b""
    if len(modulus) < 384 or modulus[0] < 128 or not modulus[-1] % 2:
        sys.exit("src/update-key.xml is not a valid RSA key of at least 3072 bits")
    return modulus


def public_key(key):
    public = run("openssl", "rsa", "-in", key, "-pubout")
    details = run("openssl", "rsa", "-pubin", "-noout", "-modulus", "-text", stdin=public).decode()
    modulus = bytes.fromhex(re.search(r"^Modulus=([0-9A-F]+)$", details, re.M)[1])
    if len(modulus) < 384 or "Exponent: 65537 " not in details:
        sys.exit("Use an RSA key of at least 3072 bits with exponent 65537")
    return f"<RSAKeyValue><Modulus>{base64.b64encode(modulus).decode()}</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"


def sign(package, key, public):
    """Signs with one openssl call, so it asks for a passphrase once. The check needs only the public key."""
    signature = run("openssl", "dgst", "-sha256", "-sign", str(key), str(package))
    modulus = modulus_of(public)
    # PKCS #1 v1.5: padding, the fixed prefix for SHA-256 and the hash
    digest = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(package.read_bytes()).digest()
    expected = b"\0\1" + b"\xff" * (len(modulus) - len(digest) - 3) + b"\0" + digest
    if pow(int.from_bytes(signature, "big"), 65537, int.from_bytes(modulus, "big")) != int.from_bytes(expected, "big"):
        sys.exit("Installed apps do not accept this private key: their src/update-key.xml has another one")
    return signature


def release_notes(version):
    parts = re.split(r"^## (.+)$", (ROOT / "CHANGELOG.md").read_text(), flags=re.M)
    if len(parts) < 3 or parts[1].strip() != version or not parts[2].strip():
        sys.exit(f"Start CHANGELOG.md with a '## {version}' section that says what changed")
    return parts[2].strip() + "\n"


def build(target):
    """Same commit, same bytes: contents from git, fixed order, dates and rights, no compression."""
    with zipfile.ZipFile(target, "w", zipfile.ZIP_STORED) as package:
        for name in sorted(git("ls-tree", "-r", "--name-only", "HEAD", "--", *PACKAGED).splitlines()):
            if not re.fullmatch(r"[\w-]+(\.[\w-]+)*(/[\w-]+(\.[\w-]+)*)*", name, re.A):
                sys.exit(f"The app refuses this file name: {name}")
            entry = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o644 << 16
            package.writestr(entry, run("git", "show", f"HEAD:{name}"))


def main():
    new_key = "--new-key" in sys.argv
    if new_key:
        sys.argv.remove("--new-key")
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    if sys.argv[1] == "--public-key":
        print(public_key(str(Path(sys.argv[2]).resolve())))
        return
    key, output = (Path(argument).resolve() for argument in sys.argv[1:])
    if git("status", "--porcelain"):
        sys.exit("Commit or set aside your changes first")
    version = (ROOT / "src/version.txt").read_text().strip()
    if not re.fullmatch(r"\d{1,4}(\.\d{1,4}){2}", version):
        sys.exit("Write src/version.txt as 1.0.0")
    if set(re.findall(r"refs/tags/(\S+?)(?:\^\{\})?$", git("ls-remote", "--tags", "origin"), re.M)) - set(git("tag").splitlines()):
        sys.exit("Run git fetch --tags first: GitHub has tags that are missing here")
    released = [tuple(map(int, tag[1:].split("."))) for tag in git("tag").splitlines() if re.fullmatch(r"v\d+\.\d+\.\d+", tag)]
    if released and tuple(map(int, version.split("."))) <= max(released):
        sys.exit(f"Raise src/version.txt: {version} is not newer than the last release tag")
    notes = release_notes(version)
    repository = re.search(r"github\.com[:/]([\w.-]+/[\w.-]+?)(\.git)?$", git("remote", "get-url", "origin"))
    if not repository:
        sys.exit("Run this in the checkout of the public GitHub repository")
    # Installed apps check with the key of the version they have.
    installed = "v%d.%d.%d" % max(released) if released else "HEAD"
    public = git("show", f"{installed}:src/update-key.xml")
    packaged = git("show", "HEAD:src/update-key.xml")
    modulus_of(packaged)
    if (packaged != public) != new_key:
        sys.exit("src/update-key.xml differs from the last release: add --new-key if that is meant" if not new_key
                 else "--new-key: src/update-key.xml is still the key of the last release")
    output.mkdir(parents=True, exist_ok=True)
    package = output / f"backup-tray-{version}.zip"
    signature = Path(f"{package}.sig")
    notes_file = output / f"notes-{version}.md"
    build(package)
    signature.write_bytes(sign(package, key, public))
    notes_file.write_text(notes)
    print("Ready. Push this commit, then publish with:\n")
    print(shlex.join(["gh", "release", "create", f"v{version}", str(package), str(signature), "--repo", repository[1],
                      "--target", git("rev-parse", "HEAD"), "--title", version, "--notes-file", str(notes_file)]))


if __name__ == "__main__":
    main()
