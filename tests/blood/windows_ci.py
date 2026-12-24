"""Prepare pinned inputs and test the two extracted Windows packages on CI."""

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from urllib.request import urlopen
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
TEMP = Path(os.environ["RUNNER_TEMP"])
RUNTIME = (
    "nd2readsdk-shared.dll", "limfile-shared.dll", "tiff.dll", "zlib1.dll", "jpeg8.dll",
    "jbig.dll", "liblzma.dll", "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll",
)
APPLICATION = {
    "nd2-viewer.exe", "nd2bridge.dll", "libczi.dll", "turbojpeg.dll", "spng.dll", "libz.dll",
    "zstd.dll", "libzstd.dll", "readme.txt",
}
BUNDLED_DOCS = ("README.txt", "notices/nd2-runtime/NOTICE.txt", "notices/nd2-runtime/CODECS.txt")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def download(url, target, sha256):
    with urlopen(url, timeout=120) as src, target.open("xb") as dst:
        shutil.copyfileobj(src, dst)
    if digest(target) != sha256:
        raise ValueError(f"Checksum mismatch for {url}")


def prepare():
    sdk = TEMP / "Nikon runtime"
    sdk.mkdir()
    ffmpeg = TEMP / "ffmpeg.exe"
    with tempfile.TemporaryDirectory(dir=TEMP) as tmp:
        # Use the previous viewer as a pinned test fixture. Never launch
        # the installer, install a system SDK or extract the rest of the app.
        installer = Path(tmp) / "viewer.nsis"
        download("https://github.com/keejkrej/nd2-viewer/releases/download/v0.1.8/nd2-viewer-0.1.8-win64.exe",
                 installer, "5180130090ffcf9644a62ece7ff2de9b132d2feb7bd41d572ce58b32b69c885d")
        sevenzip = Path(os.environ["ProgramFiles"]) / "7-Zip/7z.exe"
        subprocess.run([sevenzip, "e", "-tNsis", "-y", f"-o{sdk}", installer, *RUNTIME], check=True)
        if {p.name.lower() for p in sdk.iterdir()} != set(RUNTIME):
            raise ValueError("Unexpected Windows runtime contents")

        wheel = Path(tmp) / "ffmpeg.whl"
        download("https://files.pythonhosted.org/packages/2c/c6/fa760e12a2483469e2bf5058c5faff664acf66cadb4df2ad6205b016a73d/"
                 "imageio_ffmpeg-0.6.0-py3-none-win_amd64.whl",
                 wheel, "02fa47c83703c37df6bfe4896aab339013f62bf02c5ebf2dce6da56af04ffc0a")
        with ZipFile(wheel) as archive, ffmpeg.open("xb") as out:
            with archive.open("imageio_ffmpeg/binaries/ffmpeg-win-x86_64-v7.1.exe") as exe:
                shutil.copyfileobj(exe, out)
    subprocess.run([ffmpeg, "-version"], check=True)
    samples = subprocess.check_output([sys.executable, "scripts/fetch-blood-samples.py", "--large"],
                                      encoding="utf-8").strip()
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
        print(f"ND2SDK_ROOT={sdk}\nFFMPEG={ffmpeg}\nND2_TEST_SAMPLES={samples}", file=env)


def unpack(archive, bundled):
    expected = archive.with_suffix(".zip.sha256").read_text(encoding="ascii").strip()
    if expected != f"{digest(archive)}  {archive.name}":
        raise ValueError(f"Invalid package checksum for {archive.name}")
    dest = TEMP / ("Bundled β" if bundled else "External β")
    dest.mkdir()
    with ZipFile(archive) as src:
        allowed = APPLICATION.union(RUNTIME) if bundled else APPLICATION
        for member in src.infolist():
            if member.is_dir():
                continue
            root, _, name = member.filename.partition("/")
            notice = name.startswith("notices/") and Path(name).suffix.lower() in ("", ".md", ".txt")
            if root != archive.stem or ".." in name.split("/") or not (notice or name.lower() in allowed):
                raise ValueError(f"Unexpected package member: {member.filename}")
        src.extractall(dest)
    folder = dest / archive.stem
    if (folder / "notices/nd2-runtime").is_dir() != bundled:
        raise ValueError(f"Runtime notice mismatch in {archive.name}")
    # The pinned x64-windows TurboJPEG port links to libspng and zlib.
    for name in ("turbojpeg.dll", "spng.dll", "libz.dll", "notices/libspng/copyright", "notices/zlib/copyright"):
        path = folder / name
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f"Missing TurboJPEG dependency in {archive.name}: {name}")
    for name in ("notices/libczi/NOTICE.txt", "notices/libczi/LICENSES/LGPL-3.0-or-later.txt"):
        if digest(folder / name) != digest(HERE.parents[1] / name):
            raise ValueError(f"libCZI notice mismatch in {archive.name}: {name}")
    if bundled:
        for dll in RUNTIME:
            if digest(folder / dll) != digest(Path(os.environ["ND2SDK_ROOT"]) / dll):
                raise ValueError(f"Bundled runtime changed: {dll}")
    return folder / "nd2-viewer.exe"


def verify():
    packages = TEMP / "packages"
    plain_zip, = packages.glob("nd2-viewer-*-windows-x64.zip")
    bundled_zip, = packages.glob("nd2-viewer-*-windows-x64-with-sdk.zip")
    plain = unpack(plain_zip, bundled=False)
    app = unpack(bundled_zip, bundled=True)
    subprocess.run([sys.executable, HERE / "smoke.py", "--inspect-only", plain], check=True)

    # Remove the test runtime as well as its override before launching the
    # bundled viewer. The extracted folder must work independently.
    sdk = TEMP / "Nikon runtime"
    if Path(os.environ.pop("ND2SDK_ROOT")) != sdk:
        raise ValueError("Expected the temporary test runtime")
    sdk.rename(sdk.with_name("unused runtime"))
    output = TEMP / "verified"
    subprocess.run([sys.executable, HERE / "reader_cases.py", app], check=True)
    subprocess.run([sys.executable, HERE / "smoke.py", "--large", "--bundled-sdk",
                    "--screenshots", output, app], check=True)
    sample = Path(os.environ["ND2_TEST_SAMPLES"]) / "dims_z5t3c2y32x32.nd2"
    subprocess.run([app, sample, "--frames", "2"], cwd=app.parent, timeout=90, check=True)

    # The SDK-free archive is the base for reconstruction. Extra files in
    # either direction would make the reconstructed package differ from CI.
    def file_names(folder):
        return {p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file()}

    plain_files = file_names(plain.parent)
    bundled_files = file_names(app.parent)
    differences = (plain_files ^ bundled_files).difference(RUNTIME, BUNDLED_DOCS)
    if differences:
        raise ValueError(f"Package file lists differ: {sorted(differences)}")

    # Preserve the exact notice bytes, including Windows line endings.
    for name in BUNDLED_DOCS:
        data = (app.parent / name).read_bytes()
        if not data or "\0" in data.decode("utf-8-sig"):
            raise ValueError(f"Expected a UTF-8 notice: {name}")
        target = output / "bundled" / name
        target.parent.mkdir(exist_ok=True, parents=True)
        target.write_bytes(data)
    with (output / "bundled-files.sha256").open("x", encoding="utf-8", newline="\n") as manifest:
        for name in sorted(bundled_files):
            sha = digest(app.parent / name)
            if name not in BUNDLED_DOCS and name not in RUNTIME and digest(plain.parent / name) != sha:
                raise ValueError(f"Package contents differ: {name}")
            print(f"{sha}  {name}", file=manifest)
    archive = output / "viewer-without-sdk.zip"
    shutil.copyfile(plain_zip, archive)
    archive.with_suffix(".zip.sha256").write_text(f"{digest(archive)}  {archive.name}\n", encoding="ascii")


if __name__ == "__main__":
    {"prepare": prepare, "verify": verify}[sys.argv[1]]()
