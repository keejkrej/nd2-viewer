"""Run python3 tests/blood/reader_cases.py after the default Blood build on macOS or Linux."""

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
BUILD = HERE.parents[1] / "build-blood"
APP = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else BUILD / "nd2-viewer"


def inspect(path, selection=None, error=None, **expected):
    args = [APP, "--inspect", path]
    if selection:
        args.extend(["--coords", selection])
    result = subprocess.run(args, capture_output=True, text=True, timeout=30)
    if error:
        assert result.returncode == 1 and error in result.stderr, result
        return
    result.check_returncode()
    report = json.loads(result.stdout)
    for key, value in expected.items():
        assert report[key] == value, (path, selection, key, report[key], value)


def run(work):
    # Reuse the same compiler and libCZI prefix as the native reader.
    cache = (BUILD / "native/CMakeCache.txt").read_text()
    paths = dict(re.findall(r"^(LIBCZI_ROOT|CMAKE_CXX_COMPILER):[^=]+=(.+)$", cache, re.M))
    prefix = Path(paths["LIBCZI_ROOT"])
    lib = next(p for p in [prefix / "lib", prefix / "lib64"] if any(p.glob("liblibCZI.*")))
    writer = work / "writer"
    subprocess.run([
        paths["CMAKE_CXX_COMPILER"], "-std=c++17", HERE / "reader_fixtures.cpp",
        "-isystem", prefix / "include/libCZI", "-L", lib, "-llibCZI",
        "-Wl,-rpath," + str(lib), "-o", writer,
    ], check=True)
    subprocess.run([writer], cwd=work, check=True)
    for z in [0, 1]:
        inspect(work / "shared.czi", str(z), width=1024, height=4, pyramid_scale=2,
                dx=0.5, dy=1, dz=2, min=200+z, max=200+z)
        inspect(work / "incomplete.czi", str(z), width=2048, height=8, pyramid_scale=1,
                dx=0.25, dy=0.5, dz=2, min=100+z, max=100+z)
        inspect(work / "partial-tiles.czi", str(z), width=2048, height=8, dx=0.25, dy=0.5, dz=2,
                min=100+z, max=200+z, sum=(300+2*z)*1024*8)
        inspect(work / "retiled.czi", str(z), width=1024, height=4, dx=0.5, dy=1, dz=2, min=300+z, max=300+z)
        inspect(work / "float.czi", str(z), encoding="float", bits=32, samples=6,
                finite_samples=3, min=-1, max=10000 if z else 1, sum=9999 if z else 0)
    inspect(work / "interior-gap.czi", width=2048, height=8, dx=0.25, dy=0.5, dz=2, min=77, max=77)
    # The first real acquisition is not at the Cartesian origin. Missing
    # channels stay black, while a missing plane must be reported by coordinate.
    sparse = work / "sparse.czi"
    inspect(sparse, coords=[0, 1], min=0, max=323, sum=323*16)
    inspect(sparse, "1,0", min=0, max=412, sum=412*16)
    inspect(sparse, "0,0", error="Z=0, Time=0")
    inspect(sparse, "0,2", error="Time=2")
    # Missing channels and holes must not bias signed maxima or lose measured zeros.
    inspect(work / "signed.czi", "0", samples=32, finite_samples=8, min=-2, max=-1, sum=-12,
            bounds=dict(x=0, y=0, width=8, height=2))
    inspect(work / "signed.czi", "1", samples=32, finite_samples=4, min=-2, max=0, sum=-3.5,
            bounds=dict(x=4, y=0, width=2, height=2))
    inspect(work / "sparse-layer.czi", width=1032, height=4, dx=0.5, dy=1, dz=2,
            samples=4128, finite_samples=4096, min=-2, max=-2, sum=-8192,
            bounds=dict(x=0, y=0, width=1032, height=4), scene_bounds=dict(x=0, y=0, width=1032, height=4))
    for t in [0, 1]:
        for z in [0, 1]:
            inspect(work / "shift.czi", f"{z},{t},0", width=96, height=44,
                    bounds=dict(x=16*t, y=4*z, width=16, height=12),
                    scene_bounds=dict(x=0, y=0, width=32, height=16))
            fixed = dict(x=80, y=32, width=16, height=12)
            inspect(work / "shift.czi", f"{z},{t},1", bounds=fixed, scene_bounds=fixed)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        run(Path(folder))
    print("Reader checks passed for pyramid coverage, spacing, occupied bounds, sparse planes and 32-bit samples.")
