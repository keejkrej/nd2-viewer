# ND2 Viewer

Explore Nikon ND2 and Zeiss CZI microscopy data in a native [Blood](https://github.com/anomalyco/blood) desktop app. Navigate time points, Z slices and positions, tune individual channels and inspect metadata. Switch to **3D** for a calibrated view of a Z stack, then drag to orbit and scroll to zoom. The 2D and 3D views keep independent display settings.

The [Blood sources](viewer/) implement the UI, contrast controls, CPU volume ray casting and export. A [C++ bridge](native/) calls Nikon’s shared ND2 SDK and libCZI.

## Build and launch

The Blood viewer has been tested on Apple Silicon. Its [native UI](https://github.com/anomalyco/blood/blob/v0.0.20/pkg/ui/README.md#add-it-to-a-project) requires macOS 15 or later and Xcode Command Line Tools 16.3 or newer. Install CMake 3.24 or newer and Nikon’s shared SDK. The build also uses Bash, Git, curl and tar. Run these commands from the repository root.

1. Unpack the Nikon SDK in `~/Documents`. The build searches for the shared SDK matching your CPU, including the nested folders in Nikon’s macOS archive. To select a different installation, set `ND2SDK_ROOT` to its directory containing `include/Nd2ReadSdk.h` and `bin/` or `lib/`, or to the unpacked parent directory.
2. Run the first build. It downloads the pinned [Blood 0.0.20](package.blood) compiler if needed and builds shared libCZI and its codecs from checksum-verified sources. Both are cached under `~/Library/Caches/nd2-viewer` on macOS. The build prints the selected SDK path.

```sh
./scripts/build-blood.sh --run
```

Choose **Open** in the window, or pass a file directly to the built executable. Setting `ND2SDK_ROOT` overrides automatic discovery for that build, including paths with spaces.

```sh
ND2SDK_ROOT="/path/to/Nikon SDK" ./scripts/build-blood.sh
./build-blood/nd2-viewer "/path/to/image.nd2"
```

Use `--dev` for a faster development build or `--nd2-only` to skip libCZI. `BLOOD_BIN` accepts an existing compiler executable and `LIBCZI_ROOT` accepts a shared libCZI installation prefix. The build places the native libraries beside the executable under `build-blood/lib/`. Keep them together when moving the executable.

Linux x86-64 and arm64 builds are experimental. Supply the matching Nikon shared SDK, Clang 19 or newer, Vulkan, `wgpu-native` v29 and the [Blood UI development dependencies](https://github.com/anomalyco/blood/blob/v0.0.20/pkg/ui/README.md#add-it-to-a-project). The Linux installer cache lives under `$XDG_CACHE_HOME/nd2-viewer` or `~/.cache/nd2-viewer`.

The build scripts do not support Windows or Intel Macs.

## Try public data

The sample downloader requires Python 3.8 or later. It checks each file’s size and SHA-256, then prints the sample directory. The [sample guide](tests/blood/README.md) lists sources, expected dimensions, storage requirements and offline verification.

```sh
samples="$(python3 scripts/fetch-blood-samples.py)"
./build-blood/nd2-viewer "$samples/dims_z5t3c2y32x32.nd2" --inspect
./build-blood/nd2-viewer "$samples/CD_s_1_t_3_c_2_z_5.czi" --3d
```

The first command after the download prints JSON for a 32 × 32 plane from a two-channel, three-timepoint, five-slice ND2. It reports the acquisition axes, pixel spacing, occupied bounds and statistics over finite samples. Pass `--coords 1,2` to select a different plane using zero-based indices in the order reported by `axes`. The second command opens the CZI stack and requires a build with CZI enabled.

For a larger example, view the 33-slice ND2 stack with the transmitted-light channel hidden. Channel indices are zero-based.

```sh
samples="$(python3 scripts/fetch-blood-samples.py --large)"
./build-blood/nd2-viewer "$samples/train_TR67_Inj7_fr50.nd2" --3d --mode balanced --hide 3
```

To capture the viewer offscreen on macOS, supply a **new** path ending in `.png` in a writable directory. The viewer refuses to overwrite an existing screenshot. Use `--inspect` separately. Run `./build-blood/nd2-viewer --help` for the full option list.

```sh
shots="$(mktemp -d)"
./build-blood/nd2-viewer "$samples/dims_z5t3c2y32x32.nd2" --coords 1,2 \
  --headless-render "$shots/view.png" --frames 2
```

## Viewing and export

- Press **⌘O** to open a file, **⌘I** for metadata, **⌘⇧I** to toggle the inspector and **⌘E** for export. Use Ctrl in place of ⌘ on Linux.
- In 2D, drag to pan, scroll to zoom and **Shift-drag** to select a region for export. Use the up and down arrows to step through Z. **⌘0** fits the image in 2D or resets the camera in 3D.
- Use the playback bar below a time series to scrub, change speed or set the frame step. Click the image, then press **Space** to play or pause and **←** or **→** to move one frame. **Space** activates a focused button. In a coordinate field, the arrow keys move the caret.
- In 3D, choose **Balanced**, **Volume** or **Detail**. The viewer uses physical voxel spacing when available. The full stack must fit a 2 GiB budget for source planes and the volume texture. The separate sample budget for each plane is 512 MiB.
- CZI tiles and scenes use a shared canvas. Missing integer samples are zero. Missing floating-point samples, including absent channels and gaps between tiles, are quiet NaNs. Raw TIFF export preserves these gaps, measured zeros and source NaNs.
- In 2D, **ZIP** saves one archive with the rendered PNG and a full-depth TIFF for every channel, including hidden channels. Choose **PNG** for the rendered frame alone or **TIFF** for separate channel files. The **Area** control defaults to **Full**. **ROI** becomes available after you draw a region in 2D.
- The TIFFs contain the active layer’s unadjusted samples. If the viewer selects a shared downsampled CZI pyramid layer, its pixels and XY spacing can differ from the full-resolution base. Large previews are limited to 16,384 pixels per edge on screen. This display limit does not reduce export resolution.
- Export a 3D view as a PNG or a time series in either mode as an MP4. Movie export substitutes black for unreadable frames or slices and writes a `.warnings.txt` report alongside the MP4 if substitutions occur.

See the [Blood UI guide](docs/blood-design.md) for histogram controls, keyboard navigation and layout conventions.

## Raw metadata

The optional [metadata query tool](tools/microscopy-metadata-query.cpp) prints raw Nikon SDK and libCZI metadata. After a build with CZI support, use a C++20 compiler to build the tool separately. These examples use the public samples above.

```sh
cmake --build build-blood/native --target microscopy-metadata-query
./build-blood/native/microscopy-metadata-query "$samples/dims_z5t3c2y32x32.nd2" frame 0
./build-blood/native/microscopy-metadata-query "$samples/CD_s_1_t_3_c_2_z_5.czi" subblock 0
```

Omit the command after the file path to print the default metadata blocks. The viewer package excludes this tool.

## Tests and packaging

MP4 export requires FFmpeg with the `libx264` encoder. Set `FFMPEG` to the executable’s absolute path to override discovery. The viewer checks `/opt/homebrew/bin/ffmpeg` and `/usr/local/bin/ffmpeg` before searching `PATH`, so Finder launches can find Homebrew installations without your shell environment.

```sh
./scripts/build-blood.sh --dev --test
samples="$(python3 scripts/fetch-blood-samples.py)"
ND2_TEST_SAMPLES="$samples" ND2_TEST_FFMPEG=1 ./scripts/build-blood.sh --test
python3 tests/blood/smoke.py
python3 tests/blood/reader_cases.py
./scripts/package-blood.sh
```

The first build runs Blood checks and tests. The second also enables the public sample and MP4 tests and produces the optimized executable. For an optimized build without the optional tests, run `./scripts/build-blood.sh`.

The smoke test checks plane statistics, verifies that screenshots leave existing files and symlinks intact, and compares offscreen views. Use `--inspect-only` to skip GPU captures or `--screenshots DIR` to keep the PNGs in a new directory. The reader test generates small CZI files to check sparse tiles, pyramid coverage and floating-point samples.

The packaging script uses the most recent complete build. Run a full build again after `--bridge-only` or a failed build. On macOS, launch the locally signed app with `open build-blood/nd2-viewer.app`. The bundle contains copies of the SDK runtime libraries. FFmpeg remains external.

On Linux the script creates `build-blood/nd2-viewer-linux-<architecture>.tar.gz`. Nikon’s Linux SDK requires a compatible `libtiff.so.5`. Install that runtime on the target system or put it in the extracted `lib/` directory. The local build can link to the host’s `libtiff.so.6` as a compatibility workaround. The archive excludes that host-specific symlink.
