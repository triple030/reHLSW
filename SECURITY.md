# Security Policy

## Supported versions

Only the latest release built from the `main` branch receives security updates. Older releases do not receive backports.

## Reporting a vulnerability

Do not open a public GitHub issue for an unpatched security vulnerability.

Report vulnerabilities privately through either channel:

- GitHub Private Vulnerability Reporting: https://github.com/triple030/reHLSW/security/advisories/new
- Email: `rehlsw@proton.me`

Include the affected version, steps to reproduce, and any relevant proof of concept or log output. The desktop app, Linux packages, `master.rehlsw.workers.dev`, and `lite.rehlsw.workers.dev` are all in scope for security reports.

## Release verification

Official releases are built from source by `.github/workflows/release.yml` from tagged commits on `main`.

Windows releases are not Authenticode-signed, so Windows SmartScreen may show a warning on first run. Verify downloaded files against `SHA256SUMS.txt` and GitHub build provenance attestations before running them.

Every release includes:

- `SHA256SUMS.txt` covering all Windows and Linux release archives, installers, and packages.
- GitHub build provenance attestations (`actions/attest-build-provenance`) for all published release artifacts.
- An ECDSA P-256 signed `update.json` manifest verified by the desktop updater before downloading or launching an update.

### Release controls

- Two-factor authentication (2FA) is enforced on the maintainer GitHub account (`triple030`).
- Releases require manual approval in the protected GitHub `release` environment before signing `update.json` and publishing.
- `.github/workflows/release.yml` pins all GitHub Actions to full commit SHAs and enforces Dart and Flutter dependency lockfiles (`--enforce-lockfile`).

## RCON transport security

Legacy RCON protocols (GoldSrc UDP, Source TCP, Rust WebRCON, Quake, and Battlefield) transmit passwords and commands unencrypted over the wire by protocol design. Use RCON only on trusted local networks or over a VPN or encrypted tunnel.

## Related documents

- Privacy and network activity disclosure: [PRIVACY.md](PRIVACY.md)
- Third-party licenses and notices: [LICENSES/THIRD-PARTY-NOTICES.md](LICENSES/THIRD-PARTY-NOTICES.md)
