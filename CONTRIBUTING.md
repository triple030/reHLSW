# Contributing to reHLSW

Contributions are welcome, including bug reports, game definitions, translations, protocol fixes, and UI improvements.

## Reporting issues

Open an issue on GitHub with the reHLSW version, operating system, steps to reproduce, and relevant log output.

Do not report security vulnerabilities in public issues. See [SECURITY.md](SECURITY.md) for private reporting via GitHub Security Advisories or `rehlsw@proton.me`.

## Development setup

Requirements:

- Flutter 3.50.1 (stable) and Dart SDK (bundled with Flutter)
- Python 3
- Windows: Visual Studio 2022 Build Tools with C++ desktop workload
- Linux: `clang cmake ninja-build pkg-config libgtk-3-dev libepoxy-dev liblzma-dev`

Run checks and tests locally before opening a pull request:

```sh
cd packages/rehlsw_core && dart pub get && dart analyze && dart test
cd ../rehlsw_platform && dart pub get && dart analyze && dart test
cd ../../app && flutter pub get && flutter analyze --no-fatal-infos && flutter test -j 2 --exclude-tags ux-crawl,slow,live,rcon-live
cd .. && python3 -I tools/qa/lang_check.py .
```

On Windows, run the final check with `py -3 -I tools/qa/lang_check.py .`.

## Pull request guidelines

- Keep pull requests focused on a single bug fix or feature.
- Add or update unit tests for protocol parsers, platform logic, or UI behavior you change.
- Update `data/lang/_template.txt` and run `tools/qa/lang_check.py` if you add or change translation keys.
- Do not commit secrets, API keys, local user profiles, or third-party proprietary game files.

## Contribution licensing

reHLSW is distributed under the GNU Affero General Public License v3.0 or later (`AGPL-3.0-or-later`, see [LICENSE.txt](LICENSE.txt)). Trademark and branding terms are set out in [TRADEMARKS.md](TRADEMARKS.md).

This document governs only voluntary upstream contributions submitted to this repository. It imposes no additional restrictions on downstream recipients exercising their rights under `AGPL-3.0-or-later`.

### Code, scripts, tools, and tests

You retain copyright in your contributions. This is a non-exclusive license grant, not a copyright assignment.

By submitting a pull request, patch, or other original contribution to source code, build scripts, tools, or tests, you license your contribution to the project and its users under `AGPL-3.0-or-later`, and you grant the project maintainer (`triple`) a perpetual, worldwide, non-exclusive, irrevocable, royalty-free, transferable, and sublicensable license to use, reproduce, modify, distribute, make available to the public, and relicense your contribution under other OSI-approved open-source licenses.

If your submission includes properly attributed third-party code under a compatible open-source license, that third-party work remains governed by its own compatible license rather than the OSI-relicensing grant above.

### Game catalog data and translations

Contributions to `data/games/`, `data/gamedownloader/`, and `data/lang/` are dedicated to the public domain under `CC0-1.0` (Creative Commons Zero 1.0 Universal, https://creativecommons.org/publicdomain/zero/1.0/), including its Section 3 Public License Fallback where a full waiver is not permitted by applicable law.

### Representations

By submitting a contribution, you confirm that your original work is yours to contribute (and that any included third-party work is clearly identified and under a compatible open-source license), that you have the legal right and any required employer authorization to grant these licenses, and that your contribution does not knowingly infringe third-party rights.

## Contact

Questions or maintainer contact: `rehlsw@proton.me`
