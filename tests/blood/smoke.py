"""Exercise the built Blood viewer with verified public images. See README.md."""

import argparse
from itertools import combinations
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
FFMPEG = os.getenv("FFMPEG") or shutil.which("ffmpeg")
if not FFMPEG and os.name != "nt":
    FFMPEG = shutil.which("ffmpeg", path="/opt/homebrew/bin:/usr/local/bin")
VIEW_WIDTH, VIEW_HEIGHT = 96, 72
STACK = "dims_z5t3c2y32x32.nd2"
CELLS = "CD_s_1_t_3_c_2_z_5.czi"
TRAIN = "train_TR67_Inj7_fr50.nd2"

# Each row records pixels (width, height, channels, significant bits), axes,
# voxel spacing (XY, Z) in µm and (min, max, sum) at the first and last plane.
# References were measured directly with Nikon's SDK and aicspylibczi.
SMALL = {
    "dims_c1y32x32.nd2": ((32, 32, 1, 16), [], (0.65245289, 0), (81, 118, 100955), None),
    "dims_t3c2y32x32.nd2": ((32, 32, 2, 16), [("time", 3)], (0.65245289, 0),
                            (85, 119, 201920), (81, 115, 201437)),
    STACK: ((32, 32, 2, 16), [("time", 3), ("z", 5)], (0.65245289, 1),
            (78, 118, 201935), (83, 119, 202312)),
    "dims_p4z5t3c2y32x32.nd2": ((32, 32, 2, 16), [("time", 3), ("position", 4), ("z", 5)],
                                (0.65245289, 1), (83, 134, 202115), (82, 114, 201557)),
    CELLS: ((240, 170, 2, 16), [("z", 5), ("time", 3)], (0.090576674, 0.32),
            (0, 13964, 80519189), (0, 17273, 91270780)),
    "mosaic_test.czi": ((1756, 624, 1, 16), [], (1.08333333, 1), (364, 65535, 7101695274), None),
    "tiles_time_z.czi": ((512, 512, 2, 8), [("z", 2), ("time", 2)], (1.66053164, 4),
                         (0, 2, 39), (0, 4, 49)),
}
LARGE = {
    "jonas_header_test1.nd2": ((696, 520, 2, 14), [("time", 7), ("z", 3)], (0.12863494, 0.5),
                               (176, 1005, 181965897), (174, 1001, 181986564)),
    TRAIN: ((512, 512, 4, 12), [("time", 1), ("z", 33)], (0.50424815, 2),
            (0, 896, 118178628), (0, 606, 116014813)),
    "rylie_SIM_A6L2m67_Reconstructed.nd2": ((1004, 1004, 3, 16), [("z", 11)], (0.0325, 0.2),
                                           (0, 64535, 4700767143), (0, 64535, 5618300347)),
    # Scenes share a canvas at their stage offsets. Empty pixels lower the minimum to zero.
    "s_3_t_1_c_3_z_5.czi": ((5476, 4029, 3, 16), [("z", 5), ("position", 3)], (1.08333333, 1),
                            (0, 4113, 1063341454), (0, 1713, 747579234)),
}


def invoke(app, *args, error=None, env=None):
    result = subprocess.run([app, *args], capture_output=True, encoding="utf-8", timeout=90, env=env)
    if error is None:
        if result.returncode == 0:
            return result.stdout
    elif result.returncode in (1, 2) and error in result.stderr:
        return
    raise AssertionError(f"{result.args} exited {result.returncode}, expected {error or 'success'}\n"
                         f"{result.stderr}{result.stdout}")


def inspect_planes(app, image, dimensions, axes, spacing, first, last):
    width, height, channels, bits = dimensions
    xy, z = spacing
    samples = width * height * channels
    selections = [([0] * len(axes), first)]
    if last:
        selections.append(([size - 1 for _, size in axes], last))
    if image.name == STACK:
        selections.append(([1, 1], (72, 118, 202109)))
    for coords, stats in selections:
        selection = ["--coords", ",".join(map(str, coords))] if any(coords) else []
        report = json.loads(invoke(app, "--inspect", image, *selection))
        expected = {
            "width": width, "height": height, "bits": bits, "encoding": "unsigned",
            "storage_bits": 8 if bits <= 8 else 16, "samples": samples, "finite_samples": samples,
            "coords": coords, "min": stats[0], "max": stats[1], "sum": stats[2],
        }
        for key, value in expected.items():
            if report[key] != value:
                raise AssertionError(f"{image.name} {coords} {key} expected {value}, got {report[key]}")
        actual_axes = [(axis["kind"], axis["size"]) for axis in report["axes"]]
        actual_spacing = [report[key] for key in ("dx", "dy", "dz")]
        if len(report["channels"]) != channels or actual_axes != axes or not all(
                math.isclose(a, b, abs_tol=1e-6) for a, b in zip(actual_spacing, (xy, xy, z))):
            raise AssertionError(f"{image.name} unexpected channels, axes or calibration\n{report}")
    print(f"Verified {image.name} ({len(selections)} raw plane{'s' if last else ''})")


def check_errors(app, cache, work, nd2_only):
    stack = cache / STACK
    # An explicit SDK override must take priority even over a bundled runtime.
    bad_sdk = dict(os.environ, ND2SDK_ROOT=str(work / "missing SDK"))
    invoke(app, stack, "--inspect", error="ND2SDK_ROOT", env=bad_sdk)
    if not nd2_only:
        invoke(app, cache / CELLS, "--inspect", env=bad_sdk)
    print("Verified invalid ND2SDK_ROOT handling")

    invoke(app, stack, "--inspect", "--coords", "1,5", error="Z=5")
    invoke(app, stack, "--inspect", "--coords", "3,0", error="Time=3")
    invoke(app, stack, "--inspect", "--coords", "0", error="coordinates")
    invoke(app, stack, "--inspect", "--coords", "-1,0", error="nonnegative")
    invoke(app, work / "missing.nd2", "--inspect", error="open")
    reject = work / "rejected.png"
    invoke(app, stack, "--headless-render", reject, "--hide", "2", error="Channel 2")
    invoke(app, cache / "dims_c1y32x32.nd2", "--headless-render", reject, "--3d", error="Z slices")
    invoke(app, stack, "--inspect", "--headless-render", reject, error="without --inspect")
    if reject.exists() or reject.is_symlink():
        raise AssertionError("An invalid request left a screenshot behind")
    print("Verified invalid coordinates, missing file, invalid channel and 2D-only rejection")

    # Probe aliases against a disposable input, never the cached public file.
    source = work / "source.nd2"
    original = stack.read_bytes()
    source.write_bytes(original)
    invoke(app, source, "--inspect")
    existing = work / "existing.png"
    existing.write_bytes(b"keep")
    hard = work / "hard.png"
    os.link(source, hard)
    link = work / "alias.png"
    dangling = work / "dangling.png"
    symlinks = []
    try:
        link.symlink_to(source)
    except OSError as exc:
        if getattr(exc, "winerror", None) != 1314:  # ERROR_PRIVILEGE_NOT_HELD
            raise
        print("Windows denied symlink creation. Testing regular files and hard links only.")
    else:
        dangling.symlink_to(reject)
        symlinks = [link, dangling]
    invoke(app, source, "--headless-render", source, error="new .png")
    for output in (existing, hard, *symlinks):
        invoke(app, source, "--headless-render", output, error="Cannot create screenshot")
    if (source.read_bytes() != original or existing.read_bytes() != b"keep" or
            hard.is_symlink() or not hard.samefile(source) or
            any(not path.is_symlink() for path in symlinks) or reject.exists()):
        raise AssertionError("A rejected screenshot changed an input or output")
    print("Verified screenshot extension, existing files and hard links" +
          (", including symlink protection" if symlinks else ""))


def viewport(app, image, output, *args):
    invoke(app, image, "--headless-render", output, "--frames", "2", *args)
    # Sample the image interior. Changing a label in the surrounding UI cannot
    # make these checks pass. Area averaging tolerates different display scales.
    pixels = subprocess.check_output([
        FFMPEG, "-v", "error", "-i", output, "-vf",
        f"crop=iw*0.44:ih*0.60:iw*0.16:ih*0.24,scale={VIEW_WIDTH}:{VIEW_HEIGHT}:flags=area",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-",
    ], timeout=30)
    if len(pixels) != VIEW_WIDTH * VIEW_HEIGHT * 3:
        raise AssertionError(f"Could not read an RGB viewport from {output}")
    return pixels


def check_views(app, image, work, coords, hide, all_channels):
    def capture(label, *args):
        pixels = viewport(app, image, work / f"{image.stem}-{label}.png", *args)
        if label == "black":
            if max(pixels) > 2:
                raise AssertionError(f"{image.name} still visible after hiding every channel")
        elif max(pixels) < 40 or len(set(pixels)) < 20:
            raise AssertionError(f"{image.name} {label} produced an empty or flat viewport")
        return pixels

    views = {
        "first": capture("first"),
        "selected": capture("selected", "--coords", coords),
        "hidden": capture("hidden", "--hide", hide),
        "3d-hidden": capture("3d-hidden", "--3d", "--hide", hide),
        "3d-selected": capture("3d-selected", "--3d", "--coords", coords),
    }
    capture("black", "--hide", all_channels)
    for mode in ("balanced", "volume", "detail"):
        views[mode] = capture(mode, "--3d", "--mode", mode)
    pairs = [("first", "selected"), ("first", "hidden"), ("balanced", "3d-hidden")]
    pairs.extend(combinations(("first", "balanced", "volume", "detail"), 2))
    pairs.append(("balanced", "3d-selected"))
    for left, right in pairs:
        changed = sum(abs(a - b) > 5 for a, b in zip(views[left], views[right]))
        # On TRAIN only Z changes. A complete 3D stack must stay the same in that case.
        expect_change = not (image.name == TRAIN and right == "3d-selected")
        if (changed >= len(views[left]) * 0.01) != expect_change:
            raise AssertionError(f"{image.name} {left} vs {right} unexpected change in "
                                 f"{changed / len(views[left]):.1%} of samples")
    # A vertical flip preserves the norm and mean. Compare dot products to
    # reject a mirrored projection without relying on an exact reference PNG.
    balanced = views["balanced"]
    row = VIEW_WIDTH * 3
    flipped = b"".join(balanced[i:i + row] for i in reversed(range(0, len(balanced), row)))
    for mode in ("volume", "detail"):
        if sum((a - b) * v for a, b, v in zip(balanced, flipped, views[mode])) <= 0:
            raise AssertionError(f"{image.name} {mode} appears vertically mirrored")
    print(f"Verified {image.name} in 2D and all three 3D modes, including channel visibility")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    executable = "nd2-viewer.exe" if os.name == "nt" else "nd2-viewer"
    parser.add_argument("app", type=Path, nargs="?", default=ROOT / "build-blood" / executable)
    parser.add_argument("--cache", type=Path, default=os.getenv("ND2_TEST_SAMPLES"))
    parser.add_argument("--large", action="store_true", help="also check the larger public stacks")
    parser.add_argument("--bundled-sdk", action="store_true", help="test without an inherited ND2SDK_ROOT")
    parser.add_argument("--nd2-only", action="store_true", help="skip CZI on an ND2-only build")
    parser.add_argument("--inspect-only", action="store_true", help="skip rendering and FFmpeg")
    parser.add_argument("--screenshots", type=Path, help="retain PNGs in a new directory")
    args = parser.parse_args()
    app = args.app.resolve()
    if not app.is_file():
        parser.error(f"Build the Blood viewer first or specify its executable. Missing {app}")
    if not args.inspect_only and not FFMPEG:
        parser.error("Install FFmpeg, set FFMPEG or use --inspect-only.")
    if args.bundled_sdk:
        os.environ.pop("ND2SDK_ROOT", None)
    verify = [sys.executable, "-X", "utf8", ROOT / "scripts/fetch-blood-samples.py", "--check"]
    if args.cache:
        verify.extend(["--cache", args.cache])
    cases = SMALL.copy()
    if args.large:
        verify.append("--large")
        cases.update(LARGE)
    cache = Path(subprocess.check_output(verify, encoding="utf-8").strip())
    for name, reference in cases.items():
        if not (args.nd2_only and name.endswith(".czi")):
            inspect_planes(app, cache / name, *reference)
    with tempfile.TemporaryDirectory(prefix="nd2 β ") as tmp:
        check_errors(app, cache, Path(tmp), args.nd2_only)
        if args.inspect_only:
            return
        work = args.screenshots or Path(tmp)
        if args.screenshots:
            work.mkdir(parents=True)
        check_views(app, cache / STACK, work, "2,4", "0", "0,1")
        if not args.nd2_only:
            check_views(app, cache / CELLS, work, "4,2", "0", "0,1")
        if args.large:
            check_views(app, cache / TRAIN, work, "0,12", "3", "0,1,2,3")


if __name__ == "__main__":
    main()
