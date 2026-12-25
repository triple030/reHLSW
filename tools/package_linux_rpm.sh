#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERSION=""
RELEASE="1"
ARCH=""
BUNDLE_DIR=""
OUT_DIR="${REPO_ROOT}/dist/release"

usage() {
  cat <<'EOF'
Usage: package_linux_rpm.sh --version VERSION --bundle DIR [--release 1] [--arch x86_64|aarch64] [--out-dir DIR]

Builds the RPM (.rpm) package for reHLSW desktop via rpmbuild.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:-}"
      shift 2
      ;;
    --release)
      RELEASE="${2:-}"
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

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([~+.][0-9A-Za-z.+]+)?$ ]]; then
  echo "Error: invalid version '${VERSION}'" >&2
  exit 1
fi

if [[ -z "${BUNDLE_DIR}" ]]; then
  echo "Error: --bundle is required" >&2
  exit 1
fi

if [[ -z "${ARCH}" ]]; then
  ARCH="$(uname -m)"
fi

case "${ARCH}" in
  x86_64|amd64|x64) RPM_ARCH="x86_64" ;;
  aarch64|arm64) RPM_ARCH="aarch64" ;;
  *)
    echo "Error: unsupported RPM architecture '${ARCH}'" >&2
    exit 1
    ;;
esac

if ! command -v rpmbuild >/dev/null 2>&1; then
  echo "Error: rpmbuild is required to build .rpm packages" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rehlsw-rpm.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

TOPDIR="${WORK}/rpmbuild"
mkdir -p "${TOPDIR}/BUILD" "${TOPDIR}/BUILDROOT" "${TOPDIR}/RPMS" "${TOPDIR}/SOURCES" "${TOPDIR}/SPECS" "${OUT_DIR}"

cp "${REPO_ROOT}/packaging/linux/rehlsw.spec" "${TOPDIR}/SPECS/rehlsw.spec"

RPM_ARGS=(
  -bb
  --target "${RPM_ARCH}"
  --define "_topdir ${TOPDIR}"
  --define "pkg_version ${VERSION}"
  --define "pkg_release ${RELEASE}"
  --define "repo_root ${REPO_ROOT}"
)

if [[ ! -d "${BUNDLE_DIR}" ]]; then
  echo "Error: bundle directory does not exist: ${BUNDLE_DIR}" >&2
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
  if [[ ! -e "${BUNDLE_DIR}/${req}" ]]; then
    echo "Error: missing required bundle file '${req}' in ${BUNDLE_DIR}" >&2
    exit 1
  fi
done
ABS_BUNDLE="$(cd "${BUNDLE_DIR}" && pwd)"
RPM_ARGS+=(--with desktop --define "bundle_dir ${ABS_BUNDLE}")

rpmbuild "${RPM_ARGS[@]}" "${TOPDIR}/SPECS/rehlsw.spec"

shopt -s nullglob
BUILT_RPMS=("${TOPDIR}/RPMS/${RPM_ARCH}"/*.rpm)
if [[ ${#BUILT_RPMS[@]} -eq 0 ]]; then
  echo "Error: rpmbuild produced no .rpm files in ${TOPDIR}/RPMS/${RPM_ARCH}" >&2
  exit 1
fi

for rpm_file in "${BUILT_RPMS[@]}"; do
  base="$(basename "${rpm_file}")"
  cp "${rpm_file}" "${OUT_DIR}/${base}"
  (cd "${OUT_DIR}" && sha256sum "${base}" > "${base}.sha256")
  echo "Built ${OUT_DIR}/${base}"
done
