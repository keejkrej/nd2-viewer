# nd2-viewer

nd2-viewer is not a qt6 desktop viewer for nd2 but ND^2 (n-dimensional data).

## Features

- Open `.nd2` files with Nikon's official SDK
- Open supported `.czi` files with libCZI (from vcpkg)
- Navigate experiment loops dynamically, including time, z, scene, rotation, illumination, phase, view, block, XY, and other SDK-exposed loops
- Render 8-bit, 16-bit, and 32-bit float image data
- Toggle channels and adjust per-channel contrast
- Use percentile-based per-channel live auto contrast with a histogram tuning dialog
- Run 2D Richardson-Lucy deconvolution previews from the current raw frame
- Switch between integrated `2D` and `3D` viewer modes for z-stacks from ND2 and CZI files
- Explore z-stacks in 3D with the VTK-backed viewer, including orbit, zoom, `Reset`, and render-mode switching
- Keep 3D channel visibility, colors, and live auto contrast independent from the main 2D view
- Export MP4 movies with explicit `start`, `end`, and `step` controls on the time axis
- Inspect attributes, experiment metadata, frame metadata, and text info
- Zoom, fit-to-window, pan, and inspect pixel values

## Build

### Dependencies (vcpkg)

Qt, VTK, ITK, and libCZI are pulled in via [vcpkg](https://vcpkg.io/) using the repo `vcpkg.json` manifest. Install vcpkg yourself; on Windows this repo expects a normal clone at `%USERPROFILE%\vcpkg` by default. The build scripts find it via `VCPKG_ROOT`, `%USERPROFILE%\vcpkg`, or `vcpkg` on `PATH`.

If you use a symlinked vcpkg location, use the helper scripts or point `VCPKG_ROOT` at the real directory. Qt rejects vcpkg build paths that go through symlinked directories.

- Windows triplet: `x64-windows` (default in `scripts/build-msvc.ps1`)
- macOS triplet: `arm64-osx` or `x64-osx` (default from `uname -m` in `scripts/build-macos.sh`)
- Linux triplet: `x64-linux` or `arm64-linux` (default from `uname -m` in `scripts/build-linux.sh`)

Install Nikon's shared ND2 SDK and point `ND2SDK_ROOT` at it:

- Windows: `C:\Program Files\nd2readsdk-shared` (or override)
- macOS: `$HOME/Documents/nd2readsdk-shared-1.7.6.0-Macos-armv8` (or override)
- Linux: `$HOME/Documents/nd2readsdk-shared` (or override)

Install manifest dependencies once (or after changing `vcpkg.json`); the first run can take a long time while VTK and ITK build:

```powershell
.\scripts\install-vcpkg-deps.ps1
```

The easiest path on Windows:

```powershell
.\scripts\build-msvc.ps1 -Configuration Debug
.\build-msvc-debug\bin\nd2-viewer.exe
```

The build script enters the Visual Studio build environment, configures CMake with the vcpkg toolchain, and builds into `build-msvc-debug` or `build-msvc-release`.

On macOS, warm up vcpkg deps first, then build:

```bash
./scripts/install-vcpkg-deps.sh
./scripts/build-macos.sh --configuration Debug
```

The macOS script also supports explicit options:

```bash
./scripts/build-macos.sh --configuration Release --build-dir build-macos-release
```

Defaults when using vcpkg:

- `ND2SDK_ROOT=$HOME/Documents/nd2readsdk-shared-1.7.6.0-Macos-armv8`
- `build_dir=build-macos-debug` or `build-macos-release`
- `--configuration` is required
- the build script runs `macdeployqt` after a successful build so the `.app` bundle is directly runnable

Override `ND2SDK_ROOT` when needed. For a non-vcpkg Qt/VTK install on macOS only, pass `--qt6-dir` and `--vtk-dir` to `build-macos.sh`.

To produce a macOS archive package, run:

```bash
./scripts/package-macos.sh
```

That script assumes a completed release build in `build-macos-release` and writes a DMG into `dist` from the already-deployed `.app` bundle.

On Linux, first install the system packages that vcpkg needs to build Qt, VTK, ITK, and libCZI. On Ubuntu/Debian:

```bash
sudo apt install -y \
  cmake ninja-build pkg-config \
  zip unzip tar curl git \
  autoconf autoconf-archive automake libtool \
  flex bison nasm \
  libgl1 libgl-dev libegl-dev libopengl-dev libglu1-mesa-dev \
  libxkbcommon0 libxkbcommon-dev libxkbcommon-x11-0 libxkbcommon-x11-dev \
  libxcb1 libxcb1-dev libxcb-* libxcb-*0-dev \
  libx11-dev libx11-xcb-dev libxext-dev libxrender-dev libxi-dev \
  libxfixes-dev libxv-dev libxrandr-dev libsm-dev \
  libdbus-1-3 libfontconfig1 libfontconfig1-dev \
  libfreetype6 libfreetype-dev libharfbuzz0b libharfbuzz-dev \
  libssl-dev libcurl4-openssl-dev \
  libtiff-dev \
  libpulse-dev libasound2-dev \
  libffi-dev
```

Why these are needed:

- `cmake`, `ninja-build`, `pkg-config` are the build tools the scripts invoke. (vcpkg also downloads its own CMake for building ports, but the system `cmake`/`ninja` configure the project itself.)
- `autoconf`, `autoconf-archive`, `automake`, `libtool` are required by vcpkg ports that use the GNU autotools flow (for example `gperf`, which is a transitive dependency of Qt/VTK).
- `flex`, `bison`, `nasm` are needed by several vcpkg ports (ITK, VTK, ffmpeg).
- The `libGL`/`libEGL`/`libopengl` and the large `libxcb-*`/`libxkbcommon*`/`libx11*` blocks are the system dependencies vcpkg needs to build Qt's `xcb` platform plugin. `CMakeLists.txt` hard-fails the Linux build if Qt is built without `xcb`.
- `libfontconfig`/`libfreetype`/`libharfbuzz`/`libdbus` are Qt runtime and build-time dependencies.
- `libssl-dev` and `libcurl4-openssl-dev` are needed by vcpkg ports that build OpenSSL and curl.
- `libtiff-dev` is used at link/runtime for the Nikon `liblimfile` shared library; the build also symlinks `libtiff.so.5` for it when only `libtiff.so.6` is present.
- `libpulse-dev` and `libasound2-dev` are needed to build `qtmultimedia` on Linux.
- `libffi-dev` is needed by glib/other ports.

Then warm up vcpkg deps and build:

```bash
./scripts/install-vcpkg-deps-linux.sh
./scripts/build-linux.sh --configuration Debug
```

Defaults when using vcpkg on Linux:

- `build_dir=build-linux-debug` or `build-linux-release`
- `ND2SDK_ROOT=$HOME/Documents/nd2readsdk-shared`
- `--configuration` is required

To produce a Linux archive package, run:

```bash
./scripts/build-linux.sh --configuration Release
./scripts/package-linux.sh
```

That script assumes a completed release build in `build-linux-release` and writes a portable archive into `dist`. The default generator is `TGZ`; use `--generator TXZ` or `--generator ZIP` if needed.

The Linux tarball bundles the app binary, the Nikon SDK shared libraries, the vcpkg shared libraries (PulseAudio, D-Bus, PipeWire), and an `install.sh` script. To install on a deployment machine:

```bash
tar xzf nd2-viewer-0.1.8-Linux.tar.gz
cd nd2-viewer-0.1.8-Linux
./install.sh
```

The `install.sh` script checks for missing runtime packages and offers to install them with `apt` (requires `sudo`). If you prefer to install them manually, the runtime packages needed on Ubuntu/Debian are:

```bash
sudo apt install -y \
  libxkbcommon0 libxkbcommon-x11-0 \
  libxcb1 libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 \
  libxcb-randr0 libxcb-render0 libxcb-render-util0 libxcb-shape0 \
  libxcb-shm0 libxcb-sync1 libxcb-util1 libxcb-xfixes0 libxcb-xinput0 \
  libxcb-xkb1 libxcb-glx0 \
  libx11-6 libx11-xcb1 libxext6 libxrender1 libxrandr2 libsm6 libice6 \
  libgl1 libegl1 libopengl0 \
  libjpeg8 libwebp7 libdeflate0 libjbig0 liblerc4 libsharpyuv0 \
  libzstd1 liblzma5 libuuid1 \
  libstdc++6 libgcc-s1
```

The install script defaults to `~/.local` as the install prefix; override with `ND2VIEWER_INSTALL_PREFIX=<dir>`. It creates a wrapper script, a `.desktop` entry, and installs the icon so the app appears in the application menu.

### Build a Windows installer

To produce a Windows installer, build a release tree and package it with CPack:

```powershell
.\scripts\build-msvc.ps1 -Configuration Release
.\scripts\package-msvc.ps1
```

That script assumes a completed release build in `build-msvc-release` and writes the package into `dist`.

Installer notes:

- The default generator is `NSIS`, which produces a standard `.exe` installer.
- Release packages use the project version string, currently `0.1.8`, for example `dist\nd2-viewer-0.1.8-win64.exe`.
- On Windows, the default install location is per-user under `%LOCALAPPDATA%\Programs\nd2-viewer`, not `Program Files`.
- `makensis.exe` must be on `PATH` for the NSIS package to be created.
- If you want a portable archive instead, run `.\scripts\package-msvc.ps1 -Generator ZIP`.
- Windows release deployments now bundle the ICU runtime set required by `Qt6Core.dll`, and packaging will stop with an error if `icu.dll`, `icuin.dll`, or `icuuc.dll` are missing from the release payload.

### Manual MSVC build

If you want to run CMake yourself, use the vcpkg toolchain (after `.\scripts\install-vcpkg-deps.ps1` or an equivalent `vcpkg install` for this manifest):

```powershell
$vs = "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"
$cmake = (Get-Command cmake.exe).Source
$vcpkgRoot = "$env:VCPKG_ROOT"
if (-not $vcpkgRoot) { $vcpkgRoot = "$env:USERPROFILE\vcpkg" }
$toolchain = "$vcpkgRoot\scripts\buildsystems\vcpkg.cmake"
cmd.exe /c "`"$vs`" -arch=x64 -host_arch=x64 && `"$cmake`" -S . -B build-msvc-debug -G Ninja -DCMAKE_BUILD_TYPE=Debug -DCMAKE_TOOLCHAIN_FILE=$toolchain -DVCPKG_TARGET_TRIPLET=x64-windows -DND2SDK_ROOT=C:/Program Files/nd2readsdk-shared && `"$cmake`" --build build-msvc-debug --config Debug -j 8"
```

Run `windeployqt` from vcpkg's Qt (`vcpkg_installed\x64-windows\tools\Qt6\bin\windeployqt.exe`) so the build tree is runnable.

## Notes

- The current implementation is read-only and focused on core viewing workflows.
- On Windows, the project supports only the MSVC Qt toolchain.
- The 3D viewer uses the VTK backend on all platforms; there is no non-VTK 3D path.
- Build and packaging behavior details for contributors and agents are documented in `AGENTS.md`.
