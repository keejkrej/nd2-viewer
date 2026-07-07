#!/bin/bash
set -euo pipefail

pkg_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app_name="nd2-viewer"
exe_name="nd2-viewer"
exe_path="${pkg_dir}/${exe_name}"

if [[ ! -x "${exe_path}" ]]; then
  echo "Error: ${exe_path} not found or not executable." >&2
  exit 1
fi

# System shared libraries the binary needs at runtime that are not bundled.
# These are present on most desktop Linux installs but may be missing on
# minimal/server/container images.
runtime_apt_packages=(
  libxkbcommon0 libxkbcommon-x11-0
  libxcb1 libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1
  libxcb-randr0 libxcb-render0 libxcb-render-util0 libxcb-shape0
  libxcb-shm0 libxcb-sync1 libxcb-util1 libxcb-xfixes0 libxcb-xinput0
  libxcb-xkb1 libxcb-glx0
  libx11-6 libx11-xcb1 libxext6 libxrender1 libxrandr2 libsm6 libice6
  libgl1 libegl1 libopengl0
  libjpeg8 libwebp7 libdeflate0 libjbig0 liblerc4 libsharpyuv0
  libzstd1 liblzma5 libuuid1
  libstdc++6 libgcc-s1
)

check_runtime_deps() {
  local missing=()
  for pkg in "${runtime_apt_packages[@]}"; do
    # dpkg-query exits non-zero if the package is not installed.
    if ! dpkg-query -W -f='${Status}' "${pkg}" 2>/dev/null | grep -q 'install ok installed'; then
      missing+=("${pkg}")
    fi
  done

  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "The following runtime packages are missing:" >&2
    printf '  %s\n' "${missing[@]}" >&2
    echo >&2
    echo "Install them with:" >&2
    echo "  sudo apt install -y ${missing[*]}" >&2
    echo >&2
    if [[ -t 0 ]]; then
      read -rp "Install missing packages now? [y/N] " answer
      case "${answer,,}" in
        y|yes)
          sudo apt install -y "${missing[@]}"
          ;;
        *)
          echo "Skipping. The app may fail to start until these are installed." >&2
          ;;
      esac
    else
      echo "Re-run this script from a terminal to install them automatically," >&2
      echo "or install them manually with the command above." >&2
    fi
  fi
}

check_runtime_deps

install_prefix="${ND2VIEWER_INSTALL_PREFIX:-${HOME}/.local}"
install_bindir="${install_prefix}/bin"
install_appdir="${install_prefix}/share/${app_name}"
install_icondir="${install_prefix}/share/icons/hicolor/scalable/apps"
install_desktopdir="${install_prefix}/share/applications"

echo "Installing ${app_name} to ${install_prefix}"
echo "  Override with ND2VIEWER_INSTALL_PREFIX=<dir> if needed."

mkdir -p "${install_bindir}" "${install_appdir}" "${install_icondir}" "${install_desktopdir}"

# Copy bundled libs and binary into the app directory.
cp -r "${pkg_dir}/lib" "${install_appdir}/" 2>/dev/null || true
cp -r "${pkg_dir}/plugins" "${install_appdir}/" 2>/dev/null || true
for so in "${pkg_dir}"/*.so "${pkg_dir}"/*.so.*; do
  [[ -f "${so}" ]] && cp -f "${so}" "${install_appdir}/" 2>/dev/null || true
done
cp -f "${exe_path}" "${install_appdir}/${exe_name}"

# Write a wrapper script that sets LD_LIBRARY_PATH for bundled libs.
wrapper="${install_bindir}/${app_name}"
cat > "${wrapper}" <<EOF
#!/bin/bash
export LD_LIBRARY_PATH="\$(readlink -f "\$(dirname "\$0")/../share/${app_name}"):\$(readlink -f "\$(dirname "\$0")/../share/${app_name}/lib"):\${LD_LIBRARY_PATH:-}"
exec "\$(readlink -f "\$(dirname "\$0")/../share/${app_name}/${exe_name}")" "\$@"
EOF
chmod +x "${wrapper}"

# Install the icon.
if [[ -f "${pkg_dir}/${app_name}.svg" ]]; then
  cp -f "${pkg_dir}/${app_name}.svg" "${install_icondir}/${app_name}.svg"
fi

# Install the .desktop file.
desktop_file="${install_desktopdir}/${app_name}.desktop"
cat > "${desktop_file}" <<EOF
[Desktop Entry]
Type=Application
Name=nd2-viewer
Comment=Qt 6 desktop viewer for Nikon ND2 and Zeiss CZI microscopy files
Exec=${wrapper} %f
Icon=${app_name}
Terminal=false
Categories=Science;Graphics;Viewer;
MimeType=application/x-nd2;image/czi;
EOF

# Update desktop database (best-effort, may not be present).
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "${install_desktopdir}" 2>/dev/null || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f "${install_prefix}/share/icons/hicolor" 2>/dev/null || true
fi

echo "Done. Installed to:"
echo "  Binary wrapper : ${wrapper}"
echo "  App directory  : ${install_appdir}"
echo "  Desktop entry  : ${desktop_file}"
echo ""
echo "You can now launch nd2-viewer from your application menu or run '${wrapper}' directly."
