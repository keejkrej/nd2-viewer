#!/usr/bin/env bash
# Sourced by build-blood.sh. Downloads and builds stay in the user's cache.
# The compiler version must match the toolchain and lock in package.blood.
version=0.0.20
if [[ "$(uname -s)" == Darwin ]]; then
  cache="${ND2_VIEWER_CACHE:-$HOME/Library/Caches/nd2-viewer}"
else
  cache="${ND2_VIEWER_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/nd2-viewer}"
fi

download_checked() {
  local url="$1" dest="$2" sha="$3"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 3 "$url" -o "$dest"
  if [[ "$(cmake -E sha256sum "$dest" | awk '{ print $1 }')" != "$sha" ]]; then
    echo "SHA-256 mismatch for $url" >&2
    return 1
  fi
}

install_blood() (
  local work
  mkdir -p "$cache"
  work="$(mktemp -d "$cache/setup.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  # Upstream's installer validates the release archive against SHA256SUMS
  # and inspects the archive paths before installing the compiler.
  download_checked "https://raw.githubusercontent.com/anomalyco/blood/v$version/tools/install/install.sh" \
    "$work/install.sh" 2e2c0e901fda87443130bc45e69678974c581a466e645b441b3dc0d0dfe44ab8
  sh "$work/install.sh" --version "$version" --root "$cache/blood" --repo anomalyco/blood
)

resolve_blood() {
  local candidate
  blood=""
  if [[ -n "${BLOOD_BIN:-}" ]]; then
    blood="$BLOOD_BIN"
  else
    for candidate in "$(command -v blood || true)" "$HOME/.blood/bin/blood" "$cache/blood/bin/blood"; do
      if [[ -x "$candidate" && "$(BLOOD_TOOLCHAIN=local "$candidate" --version)" == "blood $version "* ]]; then
        blood="$candidate"
        break
      fi
    done
    if [[ -z "${blood:-}" ]]; then
      install_blood
      blood="$cache/blood/bin/blood"
    fi
  fi
  "$blood" --version
}

install_libczi() (
  local prefix="$1" work
  local jpeg_rev=fa224ebee479046c179605a7070e02f81910c786
  local jobs="${CMAKE_BUILD_PARALLEL_LEVEL:-4}"
  mkdir -p "$cache"
  work="$(mktemp -d "$cache/setup.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  cd "$work"
  download_checked "https://codeload.github.com/ZEISS/libczi/tar.gz/$czi_rev" libczi.tar.gz \
    e0919f6231620ac577e9c4f7b18d48ea2476b6d698b39eceaba8ab032aa4d34b
  download_checked https://gitlab.com/libeigen/eigen/-/archive/3.4.0/eigen-3.4.0.tar.gz eigen.tar.gz \
    8586084f71f9bde545ee7fa6d00288b264a2b7ac3607b974e54d13e7162c1c72
  download_checked "https://codeload.github.com/libjpeg-turbo/libjpeg-turbo/tar.gz/$jpeg_rev" jpeg.tar.gz \
    ecb1286f00d4238f327f2b3d05a004deac061f04605b378ce372aeb26e0575e4
  download_checked https://codeload.github.com/facebook/zstd/tar.gz/refs/tags/v1.6.0 zstd.tar.gz \
    289bb207935e5b4f241239f9832e665fa6b9636c3f87f479e125371e13842b8e
  tar -xzf jpeg.tar.gz
  tar -xzf zstd.tar.gz
  tar -xzf libczi.tar.gz
  tar -xzf eigen.tar.gz
  cmake -S eigen-3.4.0 -B eigen-build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_TESTING=OFF -DEIGEN_BUILD_DOC=OFF
  cmake --install eigen-build > /dev/null

  # Build the same two codecs as upstream from verified archives. Static PIC
  # makes libCZI relocatable, without dependencies on a package-manager tree.
  cmake -S "libjpeg-turbo-$jpeg_rev" -B jpeg-build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DENABLE_SHARED=OFF \
    -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITH_TURBOJPEG=ON
  cmake --build jpeg-build --parallel "$jobs"
  cmake --install jpeg-build > /dev/null

  cmake -S "libczi-$czi_rev" -B build -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_PREFIX_PATH="$prefix" \
    -DLIBCZI_REPOSITORY_REMOTE=https://github.com/ZEISS/libczi.git \
    -DLIBCZI_REPOSITORY_HASH="$czi_rev" -DLIBCZI_REPOSITORY_BRANCH=detached \
    -DFETCHCONTENT_SOURCE_DIR_ZSTD="$work/zstd-1.6.0" -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DLIBCZI_BUILD_PREFER_EXTERNALPACKAGE_EIGEN3=ON -DLIBCZI_BUILD_PREFER_EXTERNALPACKAGE_JPEGTURBO=ON \
    -DLIBCZI_BUILD_ENABLE_EXPERIMENTAL_FUNCTIONALITY=OFF \
    -DLIBCZI_BUILD_UNITTESTS=OFF -DLIBCZI_BUILD_DYNLIB=ON -DLIBCZI_ENABLE_INSTALL=ON
  cmake --build build --parallel "$jobs" --target libCZI
  cmake --install build > /dev/null
  cp -R "libczi-$czi_rev"/{COPYING,LICENSES,THIRD_PARTY_LICENSES.txt} "$prefix/share/libczi/"
  touch "$prefix/.ready"
)

resolve_libczi() {
  czi_rev=820597d1b7db5f60b5eb051f44e750057830b91b
  if [[ -z "${LIBCZI_ROOT:-}" ]]; then
    LIBCZI_ROOT="$cache/libczi/$czi_rev-$(uname -m)"
    if [[ ! -f "$LIBCZI_ROOT/.ready" ]]; then
      echo "Building shared libCZI and its codecs in $LIBCZI_ROOT"
      install_libczi "$LIBCZI_ROOT"
    fi
  fi
}
