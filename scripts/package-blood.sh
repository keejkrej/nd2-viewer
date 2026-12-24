#!/usr/bin/env bash
# Package the last successful build. The SDK originals stay untouched.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./scripts/package-blood.sh [--external-sdk]

By default, create a local app or Linux archive in build-blood/ with its
staged Nikon libraries. Optimized macOS builds also produce a versioned
ZIP archive and SHA-256 file in dist/.

Use --external-sdk after an optimized build to create a separate archive
in dist/ without Nikon libraries. This variant needs a separately installed
Nikon shared SDK to open ND2 images and leaves the local app untouched.
USAGE
}

external_sdk=false
case "$*" in
  "") ;;
  --external-sdk) external_sdk=true ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

cd "$(dirname "${BASH_SOURCE[0]}")/.."
build="$PWD/build-blood"
if [[ ! -f "$build/.complete" || ! -x "$build/nd2-viewer" || ! -d "$build/notices" ]]; then
  echo "No complete viewer build. Run ./scripts/build-blood.sh after a failed or --bridge-only build." >&2
  exit 1
fi
read -r version czi configuration < "$build/.complete"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$czi" =~ ^(ON|OFF)$ ]]; then
  echo "Invalid build marker. Rebuild with ./scripts/build-blood.sh." >&2
  exit 1
fi
if $external_sdk && [[ "$configuration" != Release ]]; then
  echo "Distribution needs an optimized build. Run ./scripts/build-blood.sh --external-sdk." >&2
  exit 1
fi
ext=so
if [[ "$(uname -s)" == Darwin ]]; then ext=dylib; fi
if [[ ! -f "$build/lib/libnd2bridge.$ext" ||
      ( "$czi" == ON && ! -f "$build/lib/liblibCZI.$ext" ) ]]; then
  echo "Incomplete runtime libraries. Rebuild with ./scripts/build-blood.sh before packaging." >&2
  exit 1
fi
if ! $external_sdk && [[ ! -f "$build/lib/libnd2readsdk-shared.$ext" || ! -f "$build/lib/liblimfile-shared.$ext" ]]; then
  echo "Incomplete staged Nikon SDK. Use ./scripts/package-blood.sh --external-sdk or rebuild with the SDK." >&2
  exit 1
fi
check_runtime() {
  local viewer="$1" libs="$2" error status=0
  local clean=(env -i PATH=/usr/bin:/bin)
  if ! "${clean[@]}" "$viewer" --help >/dev/null; then
    echo "Viewer runtime could not start. Check the shared libraries and rebuild before packaging." >&2
    exit 1
  fi
  if $external_sdk; then return; fi
  # --help skips the lazy SDK loader. Only a working reader reaches file open.
  if [[ "$ext" == so ]]; then clean+=("LD_LIBRARY_PATH=$libs"); fi
  error="$("${clean[@]}" ND2SDK_ROOT="$libs" "$viewer" --inspect "$stage/missing.nd2" 2>&1)" || status=$?
  if [[ "$status" != 1 || "$error" != 'The Nikon SDK could not open this ND2 file.' ]]; then
    echo "Packaged Nikon SDK probe failed (exit $status) in $libs. $error" >&2
    exit 1
  fi
}

copy_notice() {
  local source="${3:-$build/notices}/$1"
  if [[ ! -s "$source" || ! -f "$source" ]]; then
    echo "Missing notice $source. Check the project files and pinned dependencies." >&2
    exit 1
  fi
  mkdir -p "$2/$(dirname "$1")"
  cp "$source" "$2/$1"
}

copy_libczi_credits() {
  if [[ "$czi" == OFF ]]; then return; fi
  copy_notice libczi/NOTICE.txt "$1" notices
  # The upstream file contains both license texts. Some package managers
  # install only COPYING, which includes the LGPL supplement alone.
  copy_notice libczi/LICENSES/LGPL-3.0-or-later.txt "$1" notices
}

# Follow the SDK's actual load commands. Copy the needed codecs under their
# runtime names, never the whole SDK directory or links to the build machine.
copy_macos_runtime() {
  local name="$1" libs="$2" dependencies dep
  if [[ ! "$name" =~ ^lib[A-Za-z0-9._+-]+\.dylib$ || ! -f "$build/lib/$name" ]]; then
    echo "Missing or unsupported runtime library: $name" >&2
    exit 1
  fi
  if [[ -f "$libs/$name" ]]; then return; fi
  cp -L "$build/lib/$name" "$libs/"
  # The first two lines are the file name and this dylib's install name.
  dependencies="$(otool -L "$libs/$name" | awk 'NR > 2 {print $1}')"
  while IFS= read -r dep; do
    case "$dep" in
      /usr/lib/*|/System/Library/*|"") ;;
      @rpath/*|@loader_path/*) copy_macos_runtime "${dep#*/}" "$libs" ;;
      *) echo "Non-portable dependency in $name: $dep" >&2; exit 1 ;;
    esac
  done <<< "$dependencies"
}

stage_distribution() {
  local libs="$1" resources="$2" bridge="$build/lib/libnd2bridge.$ext" file soname
  mkdir -p "$libs"
  cp "$bridge" "$libs/"
  for file in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
    copy_notice "blood/$file" "$resources/notices"
  done
  if [[ "$czi" == ON ]]; then
    # Copy exactly the file the bridge loads. The local directory may also
    # contain Nikon's runtime and codecs, or absolute links to host libraries.
    if [[ "$ext" == dylib ]]; then
      soname="$(otool -L "$bridge" | awk '$1 ~ /^@rpath\/liblibCZI(\.[0-9]+)*\.dylib$/ {sub(/^@rpath\//, "", $1); print $1}')"
    else
      soname="$(patchelf --print-needed "$bridge" | awk '/^liblibCZI\.so(\.[0-9]+)*$/')"
    fi
    if [[ -z "$soname" || ! -f "$build/lib/$soname" ]]; then
      echo "Cannot locate the bridge's shared libCZI. Rebuild with the pinned dependencies." >&2
      exit 1
    fi
    cp -L "$build/lib/$soname" "$libs/"
    for file in COPYING THIRD_PARTY_LICENSES.txt LICENSES/{BSD-2-Clause,CC0-1.0,MIT}.txt; do
      copy_notice "libczi/$file" "$resources/notices"
    done
    copy_libczi_credits "$resources/notices"
  fi
  if ! $external_sdk; then
    copy_macos_runtime libnd2readsdk-shared.dylib "$libs"
    copy_macos_runtime liblimfile-shared.dylib "$libs"
    return
  fi
  cat > "$resources/README.txt" <<'README'
ND2 Viewer

For ND2 images, unpack the Nikon shared SDK under ~/Documents or set
ND2SDK_ROOT in the launch environment to its absolute installation path.
MP4 export requires FFmpeg with libx264 support. Set FFMPEG to the executable
path if it is unavailable on PATH. Third-party notices are in notices/.
README
}

publish_archive() {
  local archive="$1" target="dist/$1" path
  (cd "$stage" && cmake -E sha256sum "$archive" > "$archive.sha256")
  for path in "$target" "$target.sha256"; do
    if [[ -L "$path" || ( -e "$path" && ! -f "$path" ) ]]; then
      echo "Cannot replace non-regular file $path" >&2
      return 1
    fi
  done
  # Both renames stay on one filesystem. Restore the archive if the second fails.
  if [[ -f "$target" ]]; then cp -p "$target" "$stage/previous"; fi
  mv -f "$stage/$archive" "$target"
  if ! mv -f "$stage/$archive.sha256" "$target.sha256"; then
    if [[ -f "$stage/previous" ]]; then
      if ! mv -f "$stage/previous" "$target"; then
        trap - EXIT
        echo "Could not restore $target. Previous archive retained at $stage/previous." >&2
      fi
    else
      rm -f "$target"
    fi
    return 1
  fi
  echo "Created dist/$archive and dist/$archive.sha256"
}

staging_root="$build"
if $external_sdk || [[ "$ext" == dylib && "$configuration" == Release ]]; then
  staging_root="$PWD/dist"
  mkdir -p "$staging_root"
fi
stage="$(mktemp -d "$staging_root/.bundle.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
suffix=""
if [[ "$czi" == OFF ]]; then suffix="-nd2-only"; fi
if $external_sdk; then suffix="$suffix-external-sdk"; fi
if [[ "$(uname -s)" == Linux ]]; then
  if $external_sdk; then
    archive="nd2-viewer-$version-linux-$(uname -m)$suffix.tar.gz"
    cp "$build/nd2-viewer" "$stage/"
    stage_distribution "$stage/lib" "$stage"
    check_runtime "$stage/nd2-viewer" "$stage/lib"
    tar -C "$stage" -czf "$stage/$archive" nd2-viewer lib notices README.txt
    publish_archive "$archive"
    exit 0
  fi
  check_runtime "$build/nd2-viewer" "$build/lib"
  # The build host's compatibility symlink points at an absolute libtiff path.
  archive="nd2-viewer-linux-$(uname -m).tar.gz"
  cp -R "$build/notices" "$stage/"
  copy_libczi_credits "$stage/notices"
  copy_notice nd2-runtime/NOTICE.txt "$stage/notices" notices
  tar -C "$build" --exclude=lib/libtiff.so.5 -czf "$stage/$archive" nd2-viewer lib -C "$stage" notices
  mv "$stage/$archive" "$build/$archive"
  echo "Created $build/$archive. The target system must provide a compatible libtiff.so.5."
  exit 0
fi
if [[ "$(uname -s)" != Darwin ]]; then
  echo "Package builds are supported by this script on macOS and Linux." >&2
  exit 1
fi

app="$stage/nd2-viewer.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$build/nd2-viewer" "$contents/MacOS/"
if [[ "$configuration" == Release ]]; then
  stage_distribution "$contents/Frameworks" "$contents/Resources"
else
  cp -R "$build/lib" "$contents/Frameworks"
  cp -R "$build/notices" "$contents/Resources/"
  copy_libczi_credits "$contents/Resources/notices"
fi
if ! $external_sdk; then
  copy_notice nd2-runtime/NOTICE.txt "$contents/Resources/notices" notices
  copy_notice nd2-runtime/CODECS.txt "$contents/Resources/notices" notices
fi
# Rasterize the viewer's SVG once, then build standard and Retina icon sizes.
icons="$stage/app-icon.iconset"
mkdir "$icons"
sips --setProperty format png assets/nd2-viewer.svg --out "$stage/icon.png" >/dev/null
for size in 16 32 128 256 512; do
  base="$icons/icon_${size}x${size}"
  sips --resampleWidth "$size" "$stage/icon.png" --out "$base.png" >/dev/null
  sips --resampleWidth "$((size * 2))" "$stage/icon.png" --out "$base@2x.png" >/dev/null
done
iconutil --convert icns "$icons" --output "$contents/Resources/app-icon.icns"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>nd2-viewer</string>
  <key>CFBundleName</key><string>ND2 Viewer</string>
  <key>CFBundleIdentifier</key><string>com.nd2viewer.app.blood</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleIconFile</key><string>app-icon.icns</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$contents/Info.plist"
find "$contents/Frameworks" -type f -name '*.dylib' -exec codesign --force --sign - {} +
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
check_runtime "$contents/MacOS/nd2-viewer" "$contents/Frameworks"
if [[ "$configuration" == Release ]]; then
  archive="nd2-viewer-$version-macos-$(uname -m)$suffix.zip"
  ditto -c -k --keepParent --norsrc --noextattr "$app" "$stage/$archive"
  publish_archive "$archive"
  if $external_sdk; then exit 0; fi
fi
rm -rf "$build/nd2-viewer.app"
mv "$app" "$build/nd2-viewer.app"
echo "Created $build/nd2-viewer.app"
