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

## Licensing

reHLSW is licensed under GNU AGPL-3.0-or-later ([LICENSE.txt](LICENSE.txt)). Rules for the `reHLSW` name and icons are in [TRADEMARKS.md](TRADEMARKS.md).

You keep the copyright to your work. By opening a pull request or sending a patch, you agree that:

- Your code, scripts, tools, and tests are licensed under `AGPL-3.0-or-later`, and `triple` may also relicense them under other OSI-approved open-source licenses if ever needed. Any third-party code you include stays under its own compatible license.
- You dedicate your contributions to `data/games/`, `data/gamedownloader/`, and `data/lang/` to the public domain under `CC0-1.0` (https://creativecommons.org/publicdomain/zero/1.0/).
- You wrote the work yourself or have the right to contribute it under these terms.

## Contact

Questions: `rehlsw@proton.me`
