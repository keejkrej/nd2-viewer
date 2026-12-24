#!/usr/bin/env python3
"""Fetch the public Blood viewer test images into a user cache."""

import argparse
import hashlib
from http.client import HTTPException
import os
from pathlib import Path
import sys
import tempfile
from urllib.request import urlopen


ND2 = "https://github.com/tlambert03/nd2/releases/download/test-data/"
CZI = ("https://raw.githubusercontent.com/bioio-devs/aicspylibczi/"
       "418b4ff0a83c615e11acb80179906fd6b73493e3/c_tests/resources/")

# Name, byte count and SHA-256. See tests/blood/README.md for provenance.
SMALL = [
    ("dims_c1y32x32.nd2", 241664, "8062b313cc93399544a8c7c5d261141326634fbf0b85a73f86ef18c1f1d90f9a"),
    ("dims_t3c2y32x32.nd2", 352256, "a137dc95688f43c678b132e6e416ed18bcdd4334f9393d6208b799bd2ad959d1"),
    ("dims_z5t3c2y32x32.nd2", 462848, "8804c50fc1a166b2b97ef6c895fe12ccbb56a72d4d62da2a430919945572ca55"),
    ("dims_p4z5t3c2y32x32.nd2", 839680, "8ede83cef47dc302464fcc6bc489805436b0e54a4b0acfd77d22ae02decb6f55"),
    ("CD_s_1_t_3_c_2_z_5.czi", 3017120, "293a1e7287f680be29428ca7818a746887cb818a8247aae477f100ba44de4127"),
    ("mosaic_test.czi", 2791008, "0f9287bfc0e6bdf701186cd2408423fe9dc40b4a44af3e066159c85806f5034a"),
    ("tiles_time_z.czi", 2150208, "0d26ad9c52c31d86bbf17b347213874be00a29826268e123dfbd2ea1d84d863e"),
]
LARGE = [
    ("jonas_header_test1.nd2", 30666752, "ab054970ac2872e2616f6cde753512e66fa7057501eb881405ec5727c44a7f31"),
    ("train_TR67_Inj7_fr50.nd2", 69554176, "a50756b87c84d3c11a76a37af459573e8ef20975385f9f2ce6dcbf7a15e78f78"),
    ("rylie_SIM_A6L2m67_Reconstructed.nd2", 66940928, "fb6e2ca9e64442470e3b5885da4b96f891d694dc339dd497709aa53ae7e159d6"),
    ("s_3_t_1_c_3_z_5.czi", 14673984, "9f6a1a154385de9c5655f14df997d2d2460a7655714cc7248d11160331429c27"),
]


def default_cache():
    if sys.platform == "darwin":
        root = Path.home() / "Library" / "Caches"
    elif os.name == "nt":
        root = Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData" / "Local")
    else:
        root = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    return root / "nd2-viewer" / "blood-samples"


def verify(path, size, sha):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != size:
        raise ValueError(f"missing or incorrect file, expected {size} bytes")
    digest = hashlib.sha256()
    with path.open("rb") as src:
        for chunk in iter(lambda: src.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != sha:
        raise ValueError("SHA-256 mismatch")


def fetch(path, size, sha):
    base = ND2 if path.suffix == ".nd2" else CZI
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, suffix=".part", delete=False)
    part = Path(tmp.name)
    try:
        with tmp as dst, urlopen(base + path.name, timeout=60) as src:
            while chunk := src.read(1024 * 1024):
                if dst.tell() + len(chunk) > size:
                    raise ValueError("download exceeded expected size")
                dst.write(chunk)
        verify(part, size, sha)
        part.replace(path)
    finally:
        part.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=default_cache(), help="override sample directory")
    parser.add_argument("--large", action="store_true", help="include larger stacks (183 MiB total)")
    parser.add_argument("--check", action="store_true", help="verify cached files offline, never download")
    args = parser.parse_args()
    cache = args.cache.expanduser().resolve()
    for name, size, sha in SMALL + (LARGE if args.large else []):
        path = cache / name
        try:
            if args.check or path.exists() or path.is_symlink():
                verify(path, size, sha)
            else:
                print(f"Fetching {name} ({size:,} bytes)", file=sys.stderr)
                fetch(path, size, sha)
        except (OSError, ValueError, HTTPException) as err:
            parser.exit(1, f"{path} — {err}\n")
    print(cache)


if __name__ == "__main__":
    main()
