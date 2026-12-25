#!/usr/bin/env bash
set -euo pipefail
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERSION=""
ARCH=""
BUNDLE_DIR=""
OUT_DIR="${REPO_ROOT}/dist/release"

usage() {
  cat <<'EOF'
Usage: package_linux_deb.sh --version VERSION --bundle DIR [--arch amd64|arm64] [--out-dir DIR]

Builds the Debian (.deb) package for reHLSW desktop.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:-}"
      shift 2
      ;;
    --arch)
      ARCH="${2:-}"
      shift 2
      ;;
    --bundle)
      BUNDLE_DIR="${2:-}"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="${2:-}"
      shift 2
      ;;
    --repo-root)
      REPO_ROOT="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "${VERSION}" ]]; then
  echo "Error: --version is required" >&2
  exit 1
fi

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([~+-][0-9A-Za-z.+-]+)?$ ]]; then
  echo "Error: invalid version '${VERSION}'" >&2
  exit 1
fi

if [[ -z "${BUNDLE_DIR}" ]]; then
  echo "Error: --bundle is required" >&2
  exit 1
fi

if [[ -z "${ARCH}" ]]; then
  if command -v dpkg >/dev/null 2>&1; then
    ARCH="$(dpkg --print-architecture)"
  else
    case "$(uname -m)" in
      x86_64) ARCH="amd64" ;;
      aarch64|arm64) ARCH="arm64" ;;
      *)
        echo "Error: unsupported host architecture $(uname -m); pass --arch explicitly" >&2
        exit 1
        ;;
    esac
  fi
fi

case "${ARCH}" in
  amd64|x86_64|x64) ARCH="amd64" ;;
  arm64|aarch64) ARCH="arm64" ;;
  *)
    echo "Error: unsupported Debian architecture '${ARCH}'" >&2
    exit 1
    ;;
esac

if ! command -v dpkg-deb >/dev/null 2>&1; then
  echo "Error: dpkg-deb is required to build .deb packages" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rehlsw-deb.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

mkdir -p "${OUT_DIR}"

write_sha256() {
  local target="$1"
  local dir base
  dir="$(dirname "${target}")"
  base="$(basename "${target}")"
  (cd "${dir}" && sha256sum "${base}" > "${base}.sha256")
}

build_desktop_deb() {
  local bundle="$1"
  if [[ ! -d "${bundle}" ]]; then
    echo "Error: bundle directory does not exist: ${bundle}" >&2
    exit 1
  fi
  for req in \
    "rehlsw" \
    "lib/libapp.so" \
    "lib/libflutter_linux_gtk.so" \
    "data/icudtl.dat" \
    "data/flutter_assets/AssetManifest.bin" \
    "data/shipped/games/index.yml" \
    "data/shipped/icons/flags_atlas.png" \
    "data/shipped/icons/flags_atlas.json" \
    "data/shipped/geo/geoip.rgeo.gz"; do
    if [[ ! -e "${bundle}/${req}" ]]; then
      echo "Error: missing required bundle file '${req}' in ${bundle}" >&2
      exit 1
    fi
  done

  local pkg="${WORK}/rehlsw_${VERSION}_${ARCH}"
  mkdir -p \
    "${pkg}/DEBIAN" \
    "${pkg}/usr/lib/rehlsw" \
    "${pkg}/usr/bin" \
    "${pkg}/usr/share/rehlsw" \
    "${pkg}/usr/share/applications" \
    "${pkg}/usr/share/metainfo" \
    "${pkg}/usr/share/man/man1" \
    "${pkg}/usr/share/doc/rehlsw"

  cp -a "${bundle}/." "${pkg}/usr/lib/rehlsw/"
  rm -f "${pkg}/usr/lib/rehlsw/native_assets.json" "${pkg}/usr/lib/rehlsw/lib/native_assets.json"
  rm -rf "${pkg}/usr/lib/rehlsw/data/user"
  find "${pkg}/usr/lib/rehlsw" -type d -exec chmod 0755 {} +
  chmod 0755 "${pkg}/usr/lib/rehlsw/rehlsw"

  printf 'package=deb\nversion=%s\n' "${VERSION}" > "${pkg}/usr/lib/rehlsw/.packaged"
  chmod 0644 "${pkg}/usr/lib/rehlsw/.packaged"
  printf 'package=deb\n' > "${pkg}/usr/share/rehlsw/packaged"
  chmod 0644 "${pkg}/usr/share/rehlsw/packaged"

  ln -s /usr/lib/rehlsw/rehlsw "${pkg}/usr/bin/rehlsw"

  install -m 0644 "${REPO_ROOT}/packaging/linux/rehlsw.desktop" \
    "${pkg}/usr/share/applications/io.github.triple030.reHLSW.desktop"
  install -m 0644 "${REPO_ROOT}/packaging/linux/io.github.triple030.reHLSW.metainfo.xml" \
    "${pkg}/usr/share/metainfo/io.github.triple030.reHLSW.metainfo.xml"

  for sz in 16 22 24 32 48 64 128 256; do
    if [[ -f "${REPO_ROOT}/assets/icons/app-icon-${sz}.png" ]]; then
      install -d "${pkg}/usr/share/icons/hicolor/${sz}x${sz}/apps"
      install -m 0644 "${REPO_ROOT}/assets/icons/app-icon-${sz}.png" \
        "${pkg}/usr/share/icons/hicolor/${sz}x${sz}/apps/rehlsw.png"
    fi
  done
  if [[ -f "${REPO_ROOT}/assets/icons/logo.svg" ]]; then
    install -d "${pkg}/usr/share/icons/hicolor/scalable/apps"
    install -m 0644 "${REPO_ROOT}/assets/icons/logo.svg" \
      "${pkg}/usr/share/icons/hicolor/scalable/apps/rehlsw.svg"
  fi

  gzip -n -9 -c "${REPO_ROOT}/packaging/linux/rehlsw.1" > "${pkg}/usr/share/man/man1/rehlsw.1.gz"
  chmod 0644 "${pkg}/usr/share/man/man1/rehlsw.1.gz"

  {
    cat <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: reHLSW
Source: https://github.com/triple030/reHLSW

Files: *
Copyright: 2026 reHLSW authors
License: AGPL-3.0-or-later
EOF
    awk '{ sub(/\r$/, ""); if ($0 == "") print " ."; else print " " $0 }' "${REPO_ROOT}/LICENSE.txt"
  } > "${pkg}/usr/share/doc/rehlsw/copyright"
  chmod 0644 "${pkg}/usr/share/doc/rehlsw/copyright"
  if [[ -f "${REPO_ROOT}/LICENSES/THIRD-PARTY-NOTICES.md" ]]; then
    install -m 0644 "${REPO_ROOT}/LICENSES/THIRD-PARTY-NOTICES.md" \
      "${pkg}/usr/share/doc/rehlsw/THIRD-PARTY-NOTICES.md"
  fi

  local installed_kb
  installed_kb="$(du -sk "${pkg}/usr" | awk '{print $1}')"

  cat > "${pkg}/DEBIAN/control" <<EOF
Package: rehlsw
Version: ${VERSION}
Section: games
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${installed_kb}
Maintainer: triple <rehlsw@proton.me>
Homepage: https://github.com/triple030/reHLSW
Depends: libc6, libgtk-3-0t64 | libgtk-3-0, liblzma5, libepoxy0, libstdc++6, xdg-utils
Recommends: libayatana-appindicator3-1 | libappindicator3-1, zenity | kdialog, iputils-tracepath | traceroute, pulseaudio-utils | pipewire-pulse, sound-theme-freedesktop
Description: Game server browser, LAN scanner, and RCON console
 Desktop game server browser, LAN scanner, multi-version game launcher,
 and RCON administration console supporting classic and modern multiplayer
 games across 14 RCON engines.
EOF

  cat > "${pkg}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
  fi
fi
exit 0
EOF

  cat > "${pkg}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
EOF

  chmod 0755 "${pkg}/DEBIAN/postinst" "${pkg}/DEBIAN/postrm"
  chmod 0644 "${pkg}/DEBIAN/control"

  local out_deb="${OUT_DIR}/rehlsw_${VERSION}_${ARCH}.deb"
  dpkg-deb --root-owner-group --build "${pkg}" "${out_deb}"
  write_sha256 "${out_deb}"
  echo "Built ${out_deb}"
}

build_desktop_deb "${BUNDLE_DIR}"
