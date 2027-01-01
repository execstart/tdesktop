#!/usr/bin/env python3
"""Builds the FreeBSD folder that Telegram is compiled against, on Linux.

usage: sysroot.py <sysroot folder> <deps file>

FreeBSD's base system is checked against the SHA-256 below. It holds the fingerprints of the
keys that FreeBSD signs its packages with; the package list is checked with those, and each
package with the checksum in that list.

The deps file gets the origin and version of every package, for make-pkg.sh.
"""
import hashlib, io, json, os, pathlib, re, subprocess, sys, tarfile, tempfile
from concurrent.futures import ThreadPoolExecutor

RELEASE = "15.1"
BASE_SHA256 = "3768988b151c20f965679062b065c63a977d6bbb9f47fd83695ec2c40790c18f"
BASE_URL = f"https://download.freebsd.org/releases/amd64/{RELEASE}-RELEASE/base.txz"
# "quarterly", the repository that FreeBSD uses by default, has no libtde2e and an older Qt.
REPO = "https://pkg.freebsd.org/FreeBSD:15:amd64/latest/"
# Dependencies that nothing here compiles against. The ports' openssl has to stay out, because
# the packages are built with the one in the base system.
SKIP = re.compile(r"llvm|python3|py3|perl|spirv|gcc|binutils|^openssl|^telegram|cmake$")
KEEP = ("usr/local/lib/", "usr/local/include/", "usr/local/libdata/", "usr/local/share/", "usr/local/libexec/qt6/")
DROP = ("usr/local/share/doc/", "usr/local/share/locale/")


def wanted():
    here = pathlib.Path(__file__).resolve().parent
    lines = [l.strip() for f in ("depends", "build-depends") for l in (here / f).read_text().splitlines()]
    return [l for l in lines if l and not l.startswith("#")]


def download(url):
    with tempfile.NamedTemporaryFile() as f:
        subprocess.run(["curl", "-sfL", "--retry", "5", "--retry-all-errors", "-o", f.name, url], check=True)
        return pathlib.Path(f.name).read_bytes()


def unzstd(data):
    return subprocess.run(["zstd", "-dc"], input=data, stdout=subprocess.PIPE, check=True).stdout


def matches(data, expected):
    """Whether data has the checksum in the package list: SHA-256, or type 2, BLAKE2b in pkg's base 32."""
    if "$" not in expected:
        return hashlib.sha256(data).hexdigest() == expected
    n = int.from_bytes(hashlib.blake2b(data).digest(), "little")
    return expected == "2$" + "".join("ybndrfg8ejkmcpqxot1uwisza345h769"[(n >> (5 * i)) & 31] for i in range(103))


def trusted_fingerprints(folder):
    found = set()
    for f in pathlib.Path(folder).iterdir():
        text = f.read_text()
        assert re.search(r'function:\s*"?sha256"?', text), f
        found.add(re.search(r'fingerprint:\s*"?([0-9a-f]{64})"?', text)[1])
    assert found, "no trusted fingerprints"
    return found


def verify_index(archive, trusted):
    """The package list out of packagesite.pkg, once a key FreeBSD trusts has signed it."""
    files = {m.name: archive.extractfile(m).read() for m in archive if m.isfile()}
    listing = files["packagesite.yaml"]
    for name, key in files.items():
        if not name.endswith(".pub") or hashlib.sha256(key).hexdigest() not in trusted:
            continue
        sig = files[name[:-4] + ".sig"]
        if sig.startswith(b"$PKGSIGN:"):
            kind, sig = sig[len(b"$PKGSIGN:"):].split(b"$", 1)
            if kind != b"rsa":
                continue
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            (d / "key").write_bytes(key)
            (d / "sig").write_bytes(sig)
            # pkg signs the list's SHA-256, written out as text.
            (d / "data").write_text(hashlib.sha256(listing).hexdigest())
            ok = subprocess.run(["openssl", "dgst", "-sha256", "-verify", d / "key", "-signature", d / "sig", d / "data"],
                                capture_output=True)
        if ok.returncode == 0:
            print("package list signed by", hashlib.sha256(key).hexdigest())
            return listing
    sys.exit("::error::the package list isn't signed by a key FreeBSD trusts")


def unpack(package, root):
    with tarfile.open(fileobj=io.BytesIO(unzstd(package))) as t:
        for m in t:
            m.name = m.name.lstrip("/")
            if not m.name.startswith(KEEP) or m.name.startswith(DROP) or ".." in m.name.split("/"):
                continue
            if m.issym() and m.linkname.startswith("/"):
                continue
            if m.islnk():
                m.linkname = m.linkname.lstrip("/")
            t.extract(m, root, filter="tar")


def main(root, deps_file):
    root = pathlib.Path(root).resolve()
    root.mkdir(parents=True)

    base = download(BASE_URL)
    got = hashlib.sha256(base).hexdigest()
    if got != BASE_SHA256:
        sys.exit(f"::error::base.txz has SHA-256 {got}, not {BASE_SHA256}")
    subprocess.run(["tar", "-xJf", "-", "--no-same-owner", "--warning=no-unknown-keyword", "-C", root,
                    "./usr/include", "./usr/lib", "./lib", "./usr/libdata", "./usr/share/keys/pkg/trusted"],
                   input=base, check=True)
    del base

    with tarfile.open(fileobj=io.BytesIO(unzstd(download(REPO + "packagesite.pkg")))) as t:
        listing = verify_index(t, trusted_fingerprints(root / "usr/share/keys/pkg/trusted"))
    index = {}
    for line in listing.splitlines():
        p = json.loads(line)
        index.setdefault(p["name"], p)
    with open(deps_file, "w") as f:
        for n, p in index.items():
            f.write(f'  "{n}": {{origin: "{p["origin"]}", version: "{p["version"]}"}}\n')

    names, todo = set(), wanted()
    if absent := [n for n in todo if n not in index]:
        sys.exit(f"::error::not in FreeBSD's package repository: {' '.join(absent)}")
    while todo:
        n = todo.pop()
        if n not in names and not SKIP.search(n):
            names.add(n)
            todo += index[n].get("deps") or {}

    def get(n):
        data = download(REPO + index[n]["repopath"])
        if not matches(data, index[n]["sum"]):
            sys.exit(f"::error::{n} doesn't match its checksum")
        return data

    with ThreadPoolExecutor(6) as pool:
        for data in pool.map(get, sorted(names)):
            unpack(data, root)
    print(f"FreeBSD {RELEASE} with {len(names)} packages in {root}")


if __name__ == "__main__":
    main(*sys.argv[1:])
