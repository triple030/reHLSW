#!/usr/bin/env bash
set -euo pipefail

INPUT_DIR=""
OUT_DIR=""
BASE_URL="https://triple030.github.io/reHLSW"
GPG_KEY=""
SUITE="stable"
COMPONENT="main"
ORIGIN="reHLSW"
EPHEMERAL_GPG=0

usage() {
  cat <<'EOF'
Usage: build_pkg_repo.sh --input-dir DIR --out-dir DIR [options]

Builds a static, GPG-signed APT and DNF/RPM package repository from .deb and .rpm files.

Options:
  --input-dir DIR      Directory containing .deb and/or .rpm packages (searched recursively)
  --out-dir DIR        Output directory for the static repository
  --base-url URL       Public HTTPS base URL of the hosted repository
  --gpg-key ID         GPG key ID or fingerprint to sign with (optional if GPG_PRIVATE_KEY is set)
  --ephemeral-gpg      Generate a throwaway GPG key in a temporary GNUPGHOME for local testing
  --suite NAME         APT suite/codename (default: stable)
  --component NAME     APT component (default: main)
  --origin NAME        APT Origin/Label (default: reHLSW)

Environment variables:
  GPG_PRIVATE_KEY      ASCII-armored GPG private key imported into an isolated temp GNUPGHOME
  GPG_PASSPHRASE       Optional passphrase for GPG_PRIVATE_KEY or --gpg-key
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --input-dir)
      INPUT_DIR="${2:-}"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="${2:-}"
      shift 2
      ;;
    --base-url)
      BASE_URL="${2:-}"
      shift 2
      ;;
    --gpg-key)
      GPG_KEY="${2:-}"
      shift 2
      ;;
    --ephemeral-gpg)
      EPHEMERAL_GPG=1
      shift
      ;;
    --suite)
      SUITE="${2:-}"
      shift 2
      ;;
    --component)
      COMPONENT="${2:-}"
      shift 2
      ;;
    --origin)
      ORIGIN="${2:-}"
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

if [[ -z "${INPUT_DIR}" || -z "${OUT_DIR}" ]]; then
  echo "Error: --input-dir and --out-dir are required" >&2
  usage >&2
  exit 1
fi

if [[ ! -d "${INPUT_DIR}" ]]; then
  echo "Error: input directory does not exist: ${INPUT_DIR}" >&2
  exit 1
fi

if ! command -v gpg >/dev/null 2>&1; then
  echo "Error: gpg is required" >&2
  exit 1
fi

BASE_URL="${BASE_URL%/}"

if [[ ! "${BASE_URL}" =~ ^https://[A-Za-z0-9._:/-]+$ ]]; then
  echo "Error: invalid --base-url '${BASE_URL}'" >&2
  exit 1
fi
if [[ ! "${SUITE}" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "Error: invalid --suite '${SUITE}'" >&2
  exit 1
fi
if [[ ! "${COMPONENT}" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "Error: invalid --component '${COMPONENT}'" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rehlsw-repo.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

PASS_FILE=""
if [[ -n "${GPG_PASSPHRASE:-}" ]]; then
  PASS_FILE="${WORK}/gpg-passphrase"
  (
    umask 077
    printf '%s' "${GPG_PASSPHRASE}" > "${PASS_FILE}"
  )
  chmod 0600 "${PASS_FILE}"
fi

if [[ "${EPHEMERAL_GPG}" -eq 1 ]]; then
  export GNUPGHOME="${WORK}/gnupg"
  mkdir -p "${GNUPGHOME}"
  chmod 0700 "${GNUPGHOME}"
  cat > "${WORK}/gpg-batch" <<'EOF'
%echo Generating ephemeral reHLSW test signing key
Key-Type: RSA
Key-Length: 2048
Name-Real: reHLSW Ephemeral Test Key
Name-Email: rehlsw@proton.me
Expire-Date: 1d
%no-protection
%commit
EOF
  gpg_log="${WORK}/gpg.log"
  if ! gpg --batch --generate-key "${WORK}/gpg-batch" >"${gpg_log}" 2>&1; then
    cat "${gpg_log}" >&2
    exit 1
  fi
  GPG_KEY="$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr:/ {print $10; exit}')"
  echo "Generated ephemeral GPG key: ${GPG_KEY}"
elif [[ -n "${GPG_PRIVATE_KEY:-}" ]]; then
  export GNUPGHOME="${WORK}/gnupg"
  mkdir -p "${GNUPGHOME}"
  chmod 0700 "${GNUPGHOME}"
  gpg_log="${WORK}/gpg.log"
  if ! printf '%s\n' "${GPG_PRIVATE_KEY}" | gpg --batch --import >"${gpg_log}" 2>&1; then
    cat "${gpg_log}" >&2
    exit 1
  fi
  if [[ -z "${GPG_KEY}" ]]; then
    GPG_KEY="$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr:/ {print $10; exit}')"
  fi
fi

if [[ -z "${GPG_KEY}" ]]; then
  echo "Error: no GPG signing key configured (pass --gpg-key, set GPG_PRIVATE_KEY, or use --ephemeral-gpg)" >&2
  exit 1
fi

gpg_sign_common=(--batch --yes --digest-algo SHA256 --local-user "${GPG_KEY}")
if [[ -n "${PASS_FILE}" ]]; then
  gpg_sign_common+=(--pinentry-mode loopback --passphrase-file "${PASS_FILE}")
fi

ABS_INPUT="$(cd "${INPUT_DIR}" && pwd -P)"
mkdir -p "${OUT_DIR}"
ABS_OUT="$(cd "${OUT_DIR}" && pwd -P)"
if [[ -z "${ABS_OUT}" || "${ABS_OUT}" == "/" || "${ABS_OUT}" == "${HOME:-}" ]]; then
  echo "Error: refusing unsafe --out-dir '${ABS_OUT}'" >&2
  exit 1
fi
if [[ "${ABS_INPUT}" == "${ABS_OUT}" || "${ABS_INPUT}" == "${ABS_OUT}/"* ]]; then
  echo "Error: --input-dir '${ABS_INPUT}' must not be inside --out-dir '${ABS_OUT}'" >&2
  exit 1
fi

rm -rf "${ABS_OUT}"
mkdir -p "${ABS_OUT}"
OUT_DIR="${ABS_OUT}"

gpg --batch --yes --export "${GPG_KEY}" > "${OUT_DIR}/rehlsw.gpg"
gpg --batch --yes --armor --export "${GPG_KEY}" > "${OUT_DIR}/rehlsw.asc"

mapfile -t DEB_FILES < <(find "${INPUT_DIR}" -type f -name '*.deb' | sort)
mapfile -t RPM_FILES < <(find "${INPUT_DIR}" -type f -name '*.rpm' | sort)

if [[ ${#DEB_FILES[@]} -eq 0 && ${#RPM_FILES[@]} -eq 0 ]]; then
  echo "Error: no .deb or .rpm files found under ${INPUT_DIR}" >&2
  exit 1
fi

build_apt_repo() {
  if ! command -v dpkg-scanpackages >/dev/null 2>&1; then
    echo "Error: dpkg-scanpackages (from dpkg-dev) is required to build the APT repository" >&2
    exit 1
  fi

  local apt_dir="${OUT_DIR}/apt"
  mkdir -p "${apt_dir}/pool/${COMPONENT}"
  cp "${OUT_DIR}/rehlsw.gpg" "${apt_dir}/rehlsw.gpg"
  cp "${OUT_DIR}/rehlsw.asc" "${apt_dir}/rehlsw.asc"

  for deb in "${DEB_FILES[@]}"; do
    local pkg_name first_char dest_dir
    pkg_name="$(dpkg-deb -f "${deb}" Package)"
    if [[ ! "${pkg_name}" =~ ^[a-z0-9][a-z0-9+.-]+$ ]] || [[ "${pkg_name}" == *".."* ]]; then
      echo "Error: invalid Debian package name '${pkg_name}' in ${deb}" >&2
      exit 1
    fi
    first_char="${pkg_name:0:1}"
    dest_dir="${apt_dir}/pool/${COMPONENT}/${first_char}/${pkg_name}"
    mkdir -p "${dest_dir}"
    cp "${deb}" "${dest_dir}/$(basename "${deb}")"
  done

  local arch_list=("amd64" "arm64")
  local dist_dir="${apt_dir}/dists/${SUITE}"
  for arch in "${arch_list[@]}"; do
    local bin_dir="${dist_dir}/${COMPONENT}/binary-${arch}"
    mkdir -p "${bin_dir}"
    (
      cd "${apt_dir}"
      dpkg-scanpackages --multiversion --arch "${arch}" "pool/${COMPONENT}" > "dists/${SUITE}/${COMPONENT}/binary-${arch}/Packages"
    )
    gzip -n -9 -k -f "${bin_dir}/Packages"
  done

  local release_file="${dist_dir}/Release"
  local release_date
  release_date="$(LC_ALL=C date -Ru)"

  {
    printf 'Origin: %s\n' "${ORIGIN}"
    printf 'Label: %s\n' "${ORIGIN}"
    printf 'Suite: %s\n' "${SUITE}"
    printf 'Codename: %s\n' "${SUITE}"
    printf 'Version: 1.0\n'
    printf 'Architectures: %s\n' "${arch_list[*]}"
    printf 'Components: %s\n' "${COMPONENT}"
    printf 'Description: %s APT repository\n' "${ORIGIN}"
    printf 'Date: %s\n' "${release_date}"

    local index_files=()
    for arch in "${arch_list[@]}"; do
      index_files+=(
        "${COMPONENT}/binary-${arch}/Packages"
        "${COMPONENT}/binary-${arch}/Packages.gz"
      )
    done

    printf 'MD5Sum:\n'
    for rel in "${index_files[@]}"; do
      local f="${dist_dir}/${rel}"
      printf ' %s %16d %s\n' "$(md5sum "${f}" | awk '{print $1}')" "$(stat -c %s "${f}")" "${rel}"
    done

    printf 'SHA256:\n'
    for rel in "${index_files[@]}"; do
      local f="${dist_dir}/${rel}"
      printf ' %s %16d %s\n' "$(sha256sum "${f}" | awk '{print $1}')" "$(stat -c %s "${f}")" "${rel}"
    done

    printf 'SHA512:\n'
    for rel in "${index_files[@]}"; do
      local f="${dist_dir}/${rel}"
      printf ' %s %16d %s\n' "$(sha512sum "${f}" | awk '{print $1}')" "$(stat -c %s "${f}")" "${rel}"
    done
  } > "${release_file}"

  gpg "${gpg_sign_common[@]}" -abs -o "${dist_dir}/Release.gpg" "${release_file}"
  gpg "${gpg_sign_common[@]}" --clearsign -o "${dist_dir}/InRelease" "${release_file}"
  echo "Built signed APT repository in ${apt_dir}"
}

build_rpm_repo() {
  if ! command -v createrepo_c >/dev/null 2>&1; then
    echo "Error: createrepo_c is required to build the DNF/RPM repository" >&2
    exit 1
  fi

  if ! command -v rpmsign >/dev/null 2>&1; then
    echo "Error: rpmsign is required to build a signed DNF/RPM repository" >&2
    exit 1
  fi

  local rpm_root="${OUT_DIR}/rpm"
  mkdir -p "${rpm_root}"
  cp "${OUT_DIR}/rehlsw.asc" "${rpm_root}/RPM-GPG-KEY-rehlsw"

  local gpg_bin rpm_sign_cmd
  gpg_bin="$(command -v gpg)"
  # rpmsign calls execve(av[0], av+1, environ), so the second gpg token is argv[0].
  if [[ -n "${PASS_FILE}" ]]; then
    rpm_sign_cmd="${gpg_bin} gpg --batch --no-verbose --no-armor --pinentry-mode loopback --passphrase-file ${PASS_FILE} --no-secmem-warning -u \"%{_gpg_name}\" -sbo %{__signature_filename} --digest-algo sha256 %{__plaintext_filename}"
  else
    rpm_sign_cmd="${gpg_bin} gpg --batch --no-verbose --no-armor --no-secmem-warning -u \"%{_gpg_name}\" -sbo %{__signature_filename} --digest-algo sha256 %{__plaintext_filename}"
  fi

  local arches_seen=()
  for rpm_file in "${RPM_FILES[@]}"; do
    local rarch=""
    if command -v rpm >/dev/null 2>&1; then
      rarch="$(rpm -qp --qf '%{ARCH}' "${rpm_file}" 2>/dev/null || true)"
    fi
    if [[ -z "${rarch}" ]]; then
      case "$(basename "${rpm_file}")" in
        *.x86_64.rpm) rarch="x86_64" ;;
        *.aarch64.rpm) rarch="aarch64" ;;
        *) rarch="" ;;
      esac
    fi
    if [[ ! "${rarch}" =~ ^(x86_64|aarch64)$ ]]; then
      echo "Error: unsupported or invalid RPM architecture '${rarch}' in ${rpm_file}" >&2
      exit 1
    fi
    mkdir -p "${rpm_root}/${rarch}"
    local dest="${rpm_root}/${rarch}/$(basename "${rpm_file}")"
    cp "${rpm_file}" "${dest}"
    rpmsign \
      --define "_signature gpg" \
      --define "__gpg ${gpg_bin}" \
      --define "_gpg_name ${GPG_KEY}" \
      --define "_gpg_digest_algo sha256" \
      --define "__gpg_sign_cmd ${rpm_sign_cmd}" \
      --addsign "${dest}" >/dev/null
    if [[ ! " ${arches_seen[*]} " =~ " ${rarch} " ]]; then
      arches_seen+=("${rarch}")
    fi
  done

  for rarch in "${arches_seen[@]}"; do
    createrepo_c --database "${rpm_root}/${rarch}" >/dev/null
    gpg "${gpg_sign_common[@]}" --detach-sign --armor \
      -o "${rpm_root}/${rarch}/repodata/repomd.xml.asc" \
      "${rpm_root}/${rarch}/repodata/repomd.xml"
  done

  cat > "${rpm_root}/rehlsw.repo" <<EOF
[rehlsw]
name=reHLSW Repository
baseurl=${BASE_URL}/rpm/\$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=${BASE_URL}/rpm/RPM-GPG-KEY-rehlsw
EOF

  echo "Built signed DNF/RPM repository in ${rpm_root} (arches: ${arches_seen[*]})"
}

if [[ ${#DEB_FILES[@]} -gt 0 ]]; then
  build_apt_repo
fi

if [[ ${#RPM_FILES[@]} -gt 0 ]]; then
  build_rpm_repo
fi

touch "${OUT_DIR}/.nojekyll"
