# reHLSW

Find live servers, skip fake listings, and join faster across 172 classic and modern games on Windows and Linux.

[Download](https://github.com/triple030/reHLSW/releases/latest) | [Try Web Lite in your browser](https://lite.rehlsw.workers.dev) | [Discord](https://discord.gg/JsQGqjFXR)

![Counter-Strike 2 server list with country flags, ping and live players](site/assets/shots/hero-browse.png)

| You want to | In reHLSW |
| --- | --- |
| Find a populated server right now | Browse 172 games with live player counts, maps, ping, offline country flags, filters, favorites, history, and LAN/VPN scanning. |
| Join a full server without spamming click | Turn on auto-retry to join the moment a slot opens. |
| Keep old game versions side by side | Launch multiple installs of the same game (such as HL 1.0.1.6, HL 1.1.1.0, CS 1.5, CS 1.6, and CS Betas) from the Games window. |
| Check a laggy route | Inspect the live ping graph or run native Traceroute (`Ctrl+T`). |
| Administer your own server | Open RCON across 14 game engines with Console (tab-completion and history), Live Chat, Players, Maps, Bans, live Log (UDP and CS2 HTTP log with UPnP), inline CVAR editor, and Match Stats. |

![Filtering a server list and joining a server](site/assets/shots/demo-find-join.webp)

## Steam games without a key

Steam server lists (CS2, CS 1.6, TF2, Left 4 Dead 2, Hell Let Loose, and others) work right away through the built-in read-only server feed at `master.rehlsw.workers.dev`. Non-Steam games (120+ games over WON2, Quake, Unreal, GameSpy, Minecraft, and community masters) and LAN scans never need a key either.

If you prefer direct live queries to Valve, you can add your own free Steam Web API key in `Settings > Master Servers > Steam`. You can also disable the built-in feed with the `Use built-in Steam server feed` checkbox or point it to your own feed URL.

The hosted Steam feed backend code is maintained separately, and the desktop app works without it.

## Fewer fake servers

Fake player counts, redirect traps, and clone spam are filtered out automatically on GoldSrc and Quake 3 lists using local checks and a shared fake-server blocklist.

Click the fake server count in the status bar to open the Hidden Servers window, see why each server was hidden, allow a server back in, or hide any server by hand. You can toggle the shared blocklist in `Settings > Master Servers > Steam`.

![Hidden servers window with the reason for each fake server](site/assets/shots/feat-fake-filter.png)

## Web Lite or desktop

Want to check servers without installing anything? [reHLSW Web Lite](https://lite.rehlsw.workers.dev) runs directly in your browser.

| Feature | Web Lite (`lite.rehlsw.workers.dev`) | Desktop (Windows and Linux) |
| --- | --- | --- |
| Games | Steam games, WARDOGS, plus 6 classics (Half-Life WON with CS 1.5, NetQuake, QuakeWorld, Quake II, Quake III Arena, Unreal Tournament) | All 172 classic and modern games |
| Server queries | Cached snapshots in browser | Direct live UDP/TCP queries and real ping |
| LAN and VPN scan | No | Yes |
| Launch games and auto-retry | Steam/web links only | Full multi-version launcher and auto-retry |
| Free game downloads | No | Yes (Games window) |
| RCON admin console | No | Yes (14 engines) |
| Country flags | Bundled | Offline bundled DB-IP atlas |

## Free games

Open the Games window to browse free clients and ports for 46 games, 34 with checked one-click downloads (such as OpenRA, Xonotic, AssaultCube, OpenTTD, Space Station 14, Luanti, DDNet, ezQuake, ioquake3, Yamagi Quake II, and OpenRCT2).

Availability varies by platform (some clients are Windows-only or link to manual release pages on Linux). Engine ports for commercial classics (such as ioquake3, ezQuake, Yamagi Quake II, and OpenRCT2) require your own original game files.

![Installing a free game from the Games window](site/assets/shots/demo-install.webp)

## Three looks

Switch live in `Settings > Interface` without restarting: 3 skins (`reHLSW`, `reHLSW Retro`, and `2003`), 20 color themes, a live theme editor (save `.yml` themes), a font picker, classic Half-Life `TrackerScheme.res` import, 3 UI sizes (`Ctrl+Plus`, `Ctrl+Minus`, `Ctrl+0`), and 29 languages.

![The 2003 skin](site/assets/shots/skin-2003.png)

## Download

Grab the latest release from [GitHub Releases](https://github.com/triple030/reHLSW/releases/latest) along with `SHA256SUMS.txt`.

### Windows (x64)

| Package | Notes |
| --- | --- |
| `rehlsw-<version>-setup.exe` | Installer. Keeps settings in `%APPDATA%\reHLSW` across updates. |
| `rehlsw-<version>-win-x64.zip` | Portable archive. Keeps settings in `data\user\` next to `rehlsw.exe`. |

Windows builds are unsigned while our SignPath Foundation open-source code signing application is pending, so Windows SmartScreen may show a warning on first run. Verify the download against `SHA256SUMS.txt` before running it, or build from source below.

### Linux (x64 and arm64)

Prebuilt `.deb`, `.rpm`, and portable `.tar.gz` packages are available on [GitHub Releases](https://github.com/triple030/reHLSW/releases/latest) for both `x86_64` (`amd64`) and `aarch64` (`arm64`). Desktop builds need GTK 3, OpenGL, and `zenity` or `kdialog` for file pickers.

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

For manual package installs and Flatpak build instructions from the manifest, see [`docs/guides/LINUX-INSTALL.md`](docs/guides/LINUX-INSTALL.md).

## Privacy

reHLSW has no accounts, no telemetry, no analytics, and no crash uploads.
Country flags run offline using a bundled GeoIP database, and every automatic check (built-in Steam feed, shared fake-server blocklist, app updates, client updates) can be turned off in Settings.
Read the full network and storage disclosure in [`PRIVACY.md`](PRIVACY.md).

## Add your own games

Drop plain YAML game definitions into your `usergames/` folder (`data\usergames\` for portable installs, `%APPDATA%\reHLSW\usergames\` on Windows installer, or `~/.config/rehlsw/usergames/` on Linux). Shipped files are kept separate so your custom games stay safe across updates.

## Code signing policy

An application for free open-source code signing by SignPath Foundation is pending. Once approved, only first-party Windows release binaries built by `.github/workflows/release.yml` (`rehlsw.exe`, `unins000.exe`, and `rehlsw-<version>-setup.exe`) will be signed. Committers, reviewers, and approvers: `triple030`.

Once approved, releases will carry this notice: Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

See [`SECURITY.md`](SECURITY.md) for the full code signing policy and how to report security issues, and [`PRIVACY.md`](PRIVACY.md) for network and storage details.

## Build from source

Requires Flutter 3.50.1 (stable), `python3`, and Visual Studio 2022 Build Tools (Windows) or `clang cmake ninja-build pkg-config libgtk-3-dev libepoxy-dev liblzma-dev` (Linux).

```sh
cd packages/rehlsw_core && dart pub get && dart test
cd ../rehlsw_platform && dart pub get && dart test
cd ../../app && flutter pub get && flutter test -j 2 --exclude-tags ux-crawl
```

Windows build and portable package:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/app/pack.ps1 -Build
```

Linux build:

```sh
cd app && flutter build linux --release --no-pub --dart-define-from-file=release.json
```

## Credits and license

Special thanks to Timo Stripf for creating the original HLSW.

reHLSW queries public community master servers and game server APIs (full list in the in-app Credits window and `docs/reference/DATA-ORIGINS.md`), including [Wardog Servers](https://wardogservers.com) by `@xcausxn` (live WARDOGS server snapshot and details API) and [WARDOGS Server List](https://wardogserverlist.com) by `@inch` (WARDOGS Steam lobby join links, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). Offline country lookup uses a modified binary conversion of [IP Geolocation by DB-IP](https://db-ip.com) (DB-IP Country Lite, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), bundled locally with no external requests) and [Country Flags](https://github.com/hampusborgos/country-flags) (Public Domain, local 3:2 flag sprite atlas).

Licensed under GNU AGPL v3.0 or later (`LICENSE.txt`). Third-party licenses, credits, and the game icon exception are listed in [`LICENSES/THIRD-PARTY-NOTICES.md`](LICENSES/THIRD-PARTY-NOTICES.md).

reHLSW is an independent community project and is not affiliated with Valve, id Software, Epic Games, EA, Activision, or any other game publisher. All game names, logos, and trademarks belong to their respective owners.
