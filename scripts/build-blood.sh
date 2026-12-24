#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./scripts/build-blood.sh [--dev] [--nd2-only] [--external-sdk] [--test] [--run [viewer arguments...]]
       ./scripts/build-blood.sh [--dev] [--nd2-only] [--external-sdk] --bridge-only

Build an optimized viewer in build-blood/ by default. --dev selects a debug
native bridge and fast Blood build. --test runs checks and tests before
launching. --run forwards all remaining arguments, including a file path.

ND2SDK_ROOT selects the shared Nikon SDK, otherwise ~/Documents is searched.
--external-sdk builds without Nikon files. Only opening ND2 requires the SDK.
BLOOD_BIN and LIBCZI_ROOT select an existing compiler and shared libCZI prefix.
Missing dependencies are cached per user. --nd2-only skips libCZI.
USAGE
}

configuration=Release
czi=ON
external_sdk=OFF
tests=false
run=false
bridge_only=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dev) configuration=Debug ;;
    --nd2-only) czi=OFF ;;
    --external-sdk) external_sdk=ON ;;
    --test) tests=true ;;
    --bridge-only) bridge_only=true ;;
    --run) run=true; shift; break ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if $bridge_only && { $tests || $run; }; then
  echo "--bridge-only cannot be combined with --test or --run" >&2
  exit 2
fi

caller="$PWD"
if [[ "$external_sdk" == OFF && -n "${ND2SDK_ROOT:-}" ]]; then
  if [[ ! -d "$ND2SDK_ROOT" ]]; then
    echo "ND2SDK_ROOT is not a directory: $ND2SDK_ROOT. Set it to the unpacked shared Nikon SDK." >&2
    exit 1
  fi
  ND2SDK_ROOT="$(cd "$ND2SDK_ROOT" && pwd)"
fi
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root="$PWD"
build="$root/build-blood"
# shellcheck source=blood-deps.sh
source scripts/blood-deps.sh
if [[ "$(uname -s)" == Darwin ]]; then
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
elif [[ "$(uname -s)" == Linux ]] && ! $bridge_only && ! command -v patchelf >/dev/null; then
  echo "Install patchelf to set the Linux viewer's runtime library path." >&2
  exit 1
fi
czi_args=(-DND2_WITH_CZI="$czi")
if [[ "$czi" == ON ]]; then
  resolve_libczi
  czi_args+=("-DLIBCZI_ROOT:PATH=$LIBCZI_ROOT")
fi

cmake -S native -B "$build/native" -DCMAKE_BUILD_TYPE="$configuration" \
  -DND2_EXTERNAL_SDK="$external_sdk" -DND2SDK_ROOT:PATH="${ND2SDK_ROOT:-}" "${czi_args[@]}"
cmake --build "$build/native" --config "$configuration" --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-4}"

# Install a clean set of runtime libraries. Switching SDKs or disabling CZI
# must not accidentally bundle a library left behind by an earlier build.
stage="$(mktemp -d "$build/.stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cmake --install "$build/native" --config "$configuration" --prefix "$stage" > /dev/null
# The manifest links against this directory. Until the executable and notices
# have also succeeded these files are for development only. A bridge-only run
# deliberately leaves the marker absent, even when an older executable exists.
rm -f "$build/.complete"
rm -rf "$build/lib"
mv "$stage/lib" "$build/lib"
if [[ "$(uname -s)" == Linux && "$external_sdk" == OFF ]]; then
  cmake -DOUT_DIR="$build/native" -P cmake/linux-ensure-libtiff5.cmake
fi
if $bridge_only; then exit 0; fi

resolve_blood
"$blood" pkg fetch
if $tests; then
  "$blood" check
  # Some native Blood tests discard DYLD_LIBRARY_PATH. Give those
  # the viewer's relative lib/ layout, and set the search path for tests that
  # run in temporary directories. Re-run when the SDK or test inputs change.
  store="$build/test-store"
  mkdir -p "$store/k2-tests"
  ln -sfn ../../lib "$store/k2-tests/lib"
  DYLD_LIBRARY_PATH="$build/lib${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" \
    LD_LIBRARY_PATH="$build/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    BLOOD_TEST_COHORT=0 BLOOD_NO_VERDICT_CACHE=1 "$blood" --db "$store" test
fi
if [[ "$configuration" == Debug ]]; then
  "$blood" build --dev -o "$stage/nd2-viewer"
else
  "$blood" build -o "$stage/nd2-viewer"
fi
if [[ "$(uname -s)" == Linux ]]; then
  # Blood rejects $ORIGIN in package manifests. Prefer the adjacent bridge
  # while preserving the UI toolkit's own search paths.
  rpath="$(patchelf --print-rpath "$stage/nd2-viewer")"
  patchelf --set-rpath '$ORIGIN/lib'"${rpath:+:$rpath}" "$stage/nd2-viewer"
fi
# Preserve the accompanying notices for local application bundles.
compiler_dir="$(dirname "$(realpath "$(command -v "$blood")")")"
mkdir -p "$stage/notices/blood"
for file in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
  if [[ -f "$compiler_dir/$file" ]]; then cp "$compiler_dir/$file" "$stage/notices/blood/"; fi
done
if [[ "$czi" == ON ]]; then
  mkdir -p "$stage/notices/libczi"
  for file in COPYING LICENSES THIRD_PARTY_LICENSES.txt copyright; do
    if [[ -e "$LIBCZI_ROOT/share/libczi/$file" ]]; then
      cp -R "$LIBCZI_ROOT/share/libczi/$file" "$stage/notices/libczi/"
    fi
  done
fi
rm -rf "$build/notices"
mv "$stage/notices" "$build/notices"
mv "$stage/nd2-viewer" "$build/nd2-viewer"
app_version="$(awk -F'"' '/^[[:space:]]*version:/ {print $2}' package.blood)"
printf '%s %s %s\n' "$app_version" "$czi" "$configuration" > "$stage/.complete"
mv "$stage/.complete" "$build/.complete"
echo "Built $build/nd2-viewer ($configuration)"
if $run; then
  cd "$caller"
  # An explicit ND2SDK_ROOT loads liblimfile outside the staged lib/ tree.
  if [[ "$(uname -s)" == Linux && -L "$build/lib/libtiff.so.5" ]]; then
    export LD_LIBRARY_PATH="$build/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  fi
  "$build/nd2-viewer" "$@"
fi
