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

## License

reHLSW is licensed under the GNU Affero General Public License v3.0 or later (`AGPL-3.0-or-later`, see [LICENSE.txt](LICENSE.txt)). By submitting a contribution, you agree to license your changes under the same license.

## Contact

Questions or maintainer contact: `rehlsw@proton.me`
