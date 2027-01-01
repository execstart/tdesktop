#!/usr/bin/env python3
"""Fails when a program needs a library or a symbol that the sysroot doesn't have.

usage: check-binary.py <program> <sysroot> [<library the program opens by itself>...]
"""
import pathlib, re, subprocess, sys


def readelf(*args):
    return subprocess.run(["readelf", "-W", *args], capture_output=True, text=True, check=True).stdout


def symbols(f, undefined):
    found = {}
    for line in readelf("--dyn-syms", f).splitlines():
        p = line.split()
        if len(p) >= 8 and p[0].endswith(":") and (p[6] == "UND") == undefined:
            found[p[7].split("@")[0]] = p[4]
    return found


def needed(f):
    return re.findall(r"NEEDED.*\[(.*)\]", readelf("-d", f))


def main(program, root, *opened):
    if "FreeBSD" not in readelf("-h", program):
        sys.exit("::error::not a FreeBSD program")

    def find(lib):
        return next((p for d in ("lib", "usr/lib", "usr/local/lib") if (p := pathlib.Path(root, d, lib)).exists()), None)

    libs = needed(program)
    missing = [lib for lib in [*libs, *opened] if find(lib) is None]
    # A name that the program no longer mentions means that fdrive changed what it opens.
    unused = [lib for lib in opened if lib.encode() not in pathlib.Path(program).read_bytes()]
    have = set().union(*(symbols(p, False).keys() for lib in libs if (p := find(lib))))
    want = symbols(program, True)
    unresolved = [s for s, bind in want.items() if bind == "GLOBAL" and s and s not in have]
    print(f"{program}: {len(libs)} libraries, {len(want)} symbols; missing libraries: {missing}; "
          f"not mentioned: {unused}; unresolved: {unresolved[:20]}")
    if missing or unused or unresolved:
        sys.exit("::error::the program wouldn't work on FreeBSD")


main(*sys.argv[1:])
