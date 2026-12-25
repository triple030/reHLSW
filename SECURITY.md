# Security Policy

## Supported versions

Only the latest release built from the `main` branch receives security updates. Older releases do not receive backports.

## Reporting a vulnerability

Do not open a public GitHub issue for an unpatched security vulnerability.

Report vulnerabilities privately through either channel:

- GitHub Private Vulnerability Reporting: https://github.com/triple030/reHLSW/security/advisories/new
- Email: `rehlsw@proton.me`

Include the affected version, steps to reproduce, and any relevant proof of concept or log output. The desktop app, Linux packages, `master.rehlsw.workers.dev`, and `lite.rehlsw.workers.dev` are all in scope for security reports.

## Code signing policy

An application for free open-source code signing by SignPath Foundation is currently pending. Until that application is approved, Windows releases are unsigned, so Windows SmartScreen may show a warning on first run. Verify downloaded files against `SHA256SUMS.txt` and GitHub build provenance attestations before running them.

Once approved, Windows release artifacts will be signed with the following notice:

Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

### Signing scope

Only first-party Windows binaries built directly from `https://github.com/triple030/reHLSW` by `.github/workflows/release.yml` are signed with the project certificate:

- `rehlsw.exe`
- `unins000.exe` (Inno Setup uninstaller stub generated during the release build)
- `rehlsw-<version>-setup.exe` (Windows installer)

Downloaded third-party game clients, third-party runtime DLLs, and game data are never signed with the project certificate.

### Governance and release controls

- Committers and reviewers: `triple030`
- Approvers: `triple030`
- Two-factor authentication (2FA) is enforced on GitHub and SignPath accounts.
- Releases require manual approval in the protected GitHub `release` environment before signing and publishing.
- `.github/workflows/release.yml` pins all GitHub Actions to full commit SHAs, enforces Dart and Flutter dependency lockfiles (`--enforce-lockfile`), and publishes GitHub build provenance attestations (`actions/attest-build-provenance`) alongside `SHA256SUMS.txt`.

## Related documents

- Privacy and network activity disclosure: [PRIVACY.md](PRIVACY.md)
- Third-party licenses and notices: [LICENSES/THIRD-PARTY-NOTICES.md](LICENSES/THIRD-PARTY-NOTICES.md)
