<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/assets/readme-logo-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="site/assets/readme-logo-light.svg">
  <img alt="reHLSW" src="site/assets/readme-logo-dark.svg" height="36">
</picture>

Game server browser, game launcher & server admin utility for Windows and Linux.

[Website](https://triple030.github.io/reHLSW/) | [Download](https://github.com/triple030/reHLSW/releases/latest) | [Microsoft Store](https://apps.microsoft.com/detail/9NDG222CBSH6) | [reHLSW Web](https://lite.rehlsw.workers.dev) | [Discord](https://discord.gg/JsQGqjFXR)

![reHLSW server browser](site/assets/shots/hero-browse.png)

## Features

### Server Browser
Support for 172 games. Scan Steam master servers, community master servers, or your LAN for game servers. Steam listings come from our master server (or locally with your own Steam Web API key). LAN/VPN scanner, custom host lists, and built-in traceroute (Ctrl+T).

### Fake Server Filter
Steam server lists for older games are flooded with fake player counts, clone farms and redirect servers. Our backend probes Steam master lists continuously and ships a live banlist that hides 400,000+ fake listings across 16 games by default (over 90% in Counter-Strike 1.6, Counter-Strike: Source, and DayZ, and nearly 90% in Half-Life). You can toggle the filter off at any time and inspect hidden entries. See the [fake server writeup](https://triple030.github.io/reHLSW/fake-servers.html) for the full numbers.

### Live Info & Filters
Click any server to preview players, scores, play time, server variables, and server add-ons. Filter by region, server name, map, ping, game mode, version, password, bots, and free slots. Auto-retry joins when a slot opens on a full server.

### Game Launcher & Open-Source Clients
Games Library with multiple installations of different versions and automatic client matching per server. Custom launch options, Steam connect or direct executable launch, client downloader for open-source clients with automatic local copy of original game assets, and auto-detection of installed Steam and retail games.

### Server Admin
RCON across 14 engines (GoldSrc, Source, Quake 3, QuakeWorld, id Tech 4, Battlefield 1942, Battlefield 2, Frostbite, BattlEye, Hell Let Loose, Rust WebRCON, Medal of Honor, PunkBuster UCON, and TrackMania GBX) with console, kick/ban, live chat, map switching, and server logs.

### Skins, Customization & Privacy
3 skins (reHLSW, reHLSW Retro, 2003), 20 color themes, live color editor, font picker, and 29 languages. Add custom games or master servers as YAML files in `usergames/` (`data/usergames/` for portable builds, `%APPDATA%\reHLSW\usergames` on Windows installer, `~/.config/rehlsw/usergames` on Linux). No account, zero telemetry, local protected storage for keys and RCON passwords.

## Download

Get reHLSW for Windows from the [Microsoft Store](https://apps.microsoft.com/detail/9NDG222CBSH6), via winget, or download Windows (installer and portable zip) and Linux (.deb, .rpm, and portable .tar.gz for x64 and arm64) packages on [GitHub Releases](https://github.com/triple030/reHLSW/releases/latest).

Windows (winget):

```powershell
winget install triple030.reHLSW
```

Debian and Ubuntu (APT):

```bash
curl -fsSL https://triple030.github.io/reHLSW/apt/rehlsw.gpg | sudo tee /usr/share/keyrings/rehlsw.gpg >/dev/null
echo "deb [signed-by=/usr/share/keyrings/rehlsw.gpg] https://triple030.github.io/reHLSW/apt stable main" | sudo tee /etc/apt/sources.list.d/rehlsw.list
sudo apt update && sudo apt install rehlsw
```

Fedora and RHEL (DNF):

```bash
sudo curl -fsSL https://triple030.github.io/reHLSW/rpm/rehlsw.repo -o /etc/yum.repos.d/rehlsw.repo
sudo dnf install rehlsw
```

For manual Linux installs and Flatpak builds, see [docs/guides/LINUX-INSTALL.md](docs/guides/LINUX-INSTALL.md).

## Build from source

Requires Flutter 3.50.1, Python 3, and VS 2022 Build Tools on Windows or GTK 3, clang, cmake, and ninja on Linux.

```bash
(cd packages/rehlsw_core && dart pub get && dart test)
(cd packages/rehlsw_platform && dart pub get && dart test)
(cd app && flutter pub get && flutter test -j 2 --exclude-tags ux-crawl,slow,live,rcon-live)
```

```powershell
# Windows build and portable package (run `flutter pub get` in app/ first)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/app/pack.ps1 -Build
```

```bash
# Linux build
cd app && flutter build linux --release --no-pub --dart-define-from-file=release.json
```

Self-builds do not include official feed credentials, so the built-in Steam server feed and shared blocklist stay disabled by default. To browse Steam server lists in a self-build, add a Steam Web API key or a custom HTTPS feed URL in `Settings > Master Servers > Steam`. Direct community master servers and LAN scans work without either.

## Credits & License

reHLSW is a new, independent open-source program written in Flutter and Dart, inspired by the original HLSW. Thanks to Timo Stripf for creating the original HLSW. Public community master servers and APIs are listed in [docs/reference/DATA-ORIGINS.md](docs/reference/DATA-ORIGINS.md). Offline country flags use [DB-IP Country Lite](https://db-ip.com) (CC BY 4.0) and [Country Flags](https://github.com/hampusborgos/country-flags) (Public Domain).

Licensed under `AGPL-3.0-or-later` ([LICENSE.txt](LICENSE.txt), [LICENSES/THIRD-PARTY-NOTICES.md](LICENSES/THIRD-PARTY-NOTICES.md)). Name and icon rules are in [TRADEMARKS.md](TRADEMARKS.md).

See [PRIVACY.md](PRIVACY.md) for network and storage details and [SECURITY.md](SECURITY.md) for security reporting and release verification.

reHLSW is an independent community project and is not affiliated with the original HLSW, Valve, id Software, Epic Games, EA, Activision, or any other game publisher.
