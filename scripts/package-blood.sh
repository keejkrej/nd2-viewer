#!/usr/bin/env bash
# Package the last successful local build. The SDK originals stay untouched.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
build="$PWD/build-blood"
if [[ ! -f "$build/.complete" || ! -x "$build/nd2-viewer" || ! -d "$build/notices" ]]; then
  echo "No complete viewer build. Run ./scripts/build-blood.sh after a failed or --bridge-only build." >&2
  exit 1
fi
read -r version czi < "$build/.complete"
ext=so
if [[ "$(uname -s)" == Darwin ]]; then ext=dylib; fi
if [[ ! -f "$build/lib/libnd2bridge.$ext" || ! -f "$build/lib/libnd2readsdk-shared.$ext" ||
      ( "$czi" == ON && ! -f "$build/lib/liblibCZI.$ext" ) ]]; then
  echo "Incomplete runtime libraries. Rebuild with ./scripts/build-blood.sh before packaging." >&2
  exit 1
fi
check_runtime() {
  # Check transitive SDK dependencies without help from the caller's library path.
  if ! env -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH -u LD_LIBRARY_PATH "$1" --help >/dev/null; then
    echo "Viewer runtime could not start. Check the shared SDK libraries and rebuild before packaging." >&2
    exit 1
  fi
}

stage="$(mktemp -d "$build/.bundle.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
if [[ "$(uname -s)" == Linux ]]; then
  check_runtime "$build/nd2-viewer"
  # The build host's compatibility symlink points at an absolute libtiff path.
  archive="nd2-viewer-linux-$(uname -m).tar.gz"
  tar -C "$build" --exclude=lib/libtiff.so.5 -czf "$stage/$archive" nd2-viewer lib notices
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
cp -R "$build/lib" "$contents/Frameworks"
cp -R "$build/notices" "$contents/Resources/"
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
check_runtime "$contents/MacOS/nd2-viewer"
rm -rf "$build/nd2-viewer.app"
mv "$app" "$build/nd2-viewer.app"
echo "Created $build/nd2-viewer.app"
