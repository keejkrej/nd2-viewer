# ND2 Viewer

Explore Nikon ND2 and Zeiss CZI microscopy data in a native [Blood](https://github.com/anomalyco/blood) desktop app. Navigate time points, Z slices and positions, tune individual channels and inspect metadata. Switch to **3D** for a calibrated view of a Z stack, then drag to orbit and scroll to zoom. The 2D and 3D views keep independent display settings.

## Open a packaged viewer

Look for these ZIPs on [GitHub Releases](https://github.com/keejkrej/nd2-viewer/releases). Both include the Nikon reader, so you can open ND2 files without installing the SDK.

| Platform | Package | How to launch |
| --- | --- | --- |
| macOS 15+ on Apple Silicon | `nd2-viewer-0.2.0-macos-arm64.zip` | Extract the ZIP and open `nd2-viewer.app`. Check the release notes for that download’s signing and notarization status. |
| Windows 10 or 11 x64 | `nd2-viewer-0.2.0-windows-x64-with-sdk.zip` | Extract the entire ZIP and run `nd2-viewer.exe`. Keep the DLLs beside it. The viewer needs AVX2, Direct3D 12 and the Microsoft Visual C++ x64 Redistributable. |

Choose **Open** and select an ND2 or CZI file. To try a known dataset, see the [public sample guide](tests/blood/README.md).

Only **MP4** export needs FFmpeg with the `libx264` encoder. Set `FFMPEG` to the executable’s absolute path or put it on `PATH`. The viewer also checks `/opt/homebrew/bin/ffmpeg` and `/usr/local/bin/ffmpeg` for Finder launches.

## Viewing and export

- Press **⌘O** to open a file, **⌘I** for metadata, **⌘⇧I** to toggle the inspector and **⌘E** for export. Use Ctrl in place of ⌘ on Windows and Linux.
- In 2D, drag to pan, scroll to zoom and **Shift-drag** to select a region for export. Use the up and down arrows to step through Z. **⌘0** fits the image in 2D or resets the camera in 3D.
- Use the playback bar below a time series to scrub, change speed or set the frame step. Click the image, then press **Space** to play or pause and **←** or **→** to move one frame. **Space** activates a focused button. In a coordinate field, the arrow keys move the caret.
- In 3D, choose **Balanced**, **Volume** or **Detail**. The viewer uses physical voxel spacing when available. The full stack must fit a 2 GiB budget for source planes and the volume texture. The separate sample budget for each plane is 512 MiB.
- CZI tiles and scenes use a shared canvas. Missing integer samples are zero. Missing floating-point samples, including absent channels and gaps between tiles, are quiet NaNs. Raw TIFF export preserves these gaps, measured zeros and source NaNs.
- In 2D, **ZIP** saves one archive with the rendered PNG and a full-depth TIFF for every channel, including hidden channels. Choose **PNG** for the rendered frame alone or **TIFF** for separate channel files. Under **Area**, **Full** is selected by default. **ROI** stays visible but disabled until you draw a region.
- The TIFFs contain the active layer’s unadjusted samples. If the viewer selects a shared downsampled CZI pyramid layer, its pixels and XY spacing can differ from the full-resolution base. Large previews are limited to 16,384 pixels per edge on screen. This display limit does not reduce export resolution.
- Export a 3D view as a PNG or a time series in either mode as an MP4. Movie export substitutes black for unreadable frames or slices and writes a `.warnings.txt` report alongside the MP4 if substitutions occur.

See the [Blood UI guide](docs/blood-design.md) for histogram controls, keyboard navigation and layout conventions.

## Build and launch

The [Blood sources](viewer/) implement the UI, contrast controls, CPU volume ray casting and export. A [C++ bridge](native/) calls Nikon’s shared ND2 SDK and libCZI. Run the commands from the repository root with Git and CMake 3.24 or newer. The scripts fetch the pinned [Blood 0.0.22](package.blood) compiler if needed and build an optimized viewer by default.

### macOS and Linux

Use Bash, curl and tar. On Apple Silicon, use macOS 15 or later and Xcode Command Line Tools 16.3 or newer. Experimental Linux x86-64 and arm64 builds also need `patchelf`, Clang 19 or newer, a Vulkan driver, `wgpu-native` v29 and the [Blood UI development packages](https://github.com/anomalyco/blood/blob/v0.0.22/pkg/ui/README.md#add-it-to-a-project).

Unpack Nikon’s shared SDK for your CPU under `~/Documents`. The build recognizes nested SDK folders, or you can set `ND2SDK_ROOT` to the absolute path of the unpacked SDK containing `include/Nd2ReadSdk.h` and the libraries in `bin/` or `lib/`. The first build compiles shared libCZI and its codecs from checksum-verified sources.

```sh
./scripts/build-blood.sh --run
```

To select a specific SDK and open a file directly, run

```sh
ND2SDK_ROOT="/path/to/Nikon SDK" ./scripts/build-blood.sh
./build-blood/nd2-viewer "/path/to/image.nd2"
```

### Windows x64

Use x64 PowerShell 7 with Visual Studio Build Tools (Desktop development with C++ and a Windows SDK), Clang 16 or newer and `lld-link.exe`. See [Blood’s Windows guide](https://github.com/anomalyco/blood/blob/v0.0.22/docs/windows-bootstrap.md) for its experimental Windows toolchain. Set `VCPKG_ROOT` to a bootstrapped vcpkg checkout for the [libCZI manifest](native/windows/vcpkg.json), or supply an existing shared installation via `LIBCZI_ROOT`.

The default SDK directory is `%ProgramFiles%\nd2readsdk-shared`. For another location, set `ND2SDK_ROOT` to the SDK root or the folder with `nd2readsdk-shared.dll` and its dependencies.

```powershell
# For a custom SDK location, uncomment and edit the following line.
# $env:ND2SDK_ROOT = 'C:\path\to\Nikon SDK'
./scripts/build-blood.ps1 -Run
```

To open a stack directly, run `./build-blood/nd2-viewer.exe 'C:\data\image.nd2' --3d`.

### Build options

| macOS and Linux | Windows | Effect |
| --- | --- | --- |
| `--dev` | `-Dev` | Build faster for development. |
| `--test` | `-Test` | Run Blood checks and tests before launch. |
| `--nd2-only` | `-Nd2Only` | Skip libCZI and disable CZI reading. |
| `--external-sdk` | `-ExternalSdk` | Build without staging Nikon libraries. You can build and open CZI files without an SDK. |

Set `BLOOD_BIN` to use an existing compiler and `LIBCZI_ROOT` to use an existing shared libCZI prefix. Set `ND2_VIEWER_CACHE` to choose where the scripts cache build dependencies. Keep `build-blood/nd2-viewer` with its `lib/` directory, or `nd2-viewer.exe` with its DLLs on Windows.

The [Nikon loader](native/nd2_sdk.cpp) runs when you open an ND2 file. An explicit `ND2SDK_ROOT` takes precedence even over the bundled runtime. Clear an invalid override to use the bundled copy. Without an override, the loader checks the bundled reader first, then `%ProgramFiles%\nd2readsdk-shared` on Windows, then named SDK folders under `~/Documents`.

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

## Raw metadata

The optional [metadata query tool](tools/microscopy-metadata-query.cpp) prints raw Nikon SDK and libCZI metadata. The target requires CZI support, a C++20 compiler and the full Nikon SDK with headers and link libraries. These macOS and Linux examples use the public samples above.

```sh
cmake --build build-blood/native --target microscopy-metadata-query
./build-blood/native/microscopy-metadata-query "$samples/dims_z5t3c2y32x32.nd2" frame 0
./build-blood/native/microscopy-metadata-query "$samples/CD_s_1_t_3_c_2_z_5.czi" subblock 0
```

Omit the command after the file path to print the default metadata blocks. The viewer package excludes this tool.

## Tests and packaging

On macOS and Linux, run the development checks, then build with the optional public samples and MP4 tests. The [sample guide](tests/blood/README.md) includes [Windows verification](tests/blood/README.md#windows-verification) and commands for testing an extracted package.

```sh
./scripts/build-blood.sh --dev --test
samples="$(python3 scripts/fetch-blood-samples.py)"
ND2_TEST_SAMPLES="$samples" ND2_TEST_FFMPEG=1 ./scripts/build-blood.sh --test
python3 tests/blood/smoke.py
python3 tests/blood/reader_cases.py
./scripts/package-blood.sh
```

The smoke test checks plane statistics, verifies that screenshots leave existing files and symlinks intact, and compares offscreen views. Use `--inspect-only` to skip GPU captures or `--screenshots DIR` to keep the PNGs in a new directory. The reader test generates small CZI files to check sparse tiles, pyramid coverage and floating-point samples.

For a bundled Windows ZIP, run these commands in x64 PowerShell 7 with the Nikon runtime available at build time.

```powershell
./scripts/build-blood.ps1 -Test
./scripts/package-blood.ps1 -IncludeNikonRuntime
```

Package a complete optimized build. Rebuild after a failed build or a bridge-only build. The macOS and Windows commands above write a versioned ZIP and a matching `.sha256` file in `dist/`. On macOS, the local packaging script creates `build-blood/nd2-viewer.app` with an ad hoc signature and skips notarization. Bundled runtime credits are in `notices/nd2-runtime/`, under `Contents/Resources/` on macOS. Keep Nikon’s SDK headers and installers outside the repository and packages.

On Linux, `./scripts/package-blood.sh` creates `build-blood/nd2-viewer-linux-<architecture>.tar.gz`. Nikon’s Linux SDK requires a compatible `libtiff.so.5` on the target system or in the extracted `lib/` directory. The archive excludes the build host’s compatibility symlink.

For a package without Nikon libraries, use `./scripts/package-blood.sh --external-sdk` or omit `-IncludeNikonRuntime` on Windows. These variants require a separate runtime to open ND2 files.
