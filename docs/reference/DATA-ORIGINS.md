# Origins of data tables

Tables and constants taken from external projects and public protocol references. Everything here was verified against live servers before use.

## Zandronum Huffman tree (`packages/rehlsw_core/lib/src/query/zandronum.dart`, `packages/rehlsw_core/lib/src/masters/tcp_masters.dart`)
- The 511-byte Huffman tree that Zandronum and its launchers use for server and master packets ("compatible" tree of the Skulltag launcher protocol).
- Source: `huffman.cpp` and `huffcodec.cpp` of Zandronum (Copyright 2009 Timothy Landers, MIT license).
- Protocol constants (challenges 199, 5660023, 5660028, query flags, game mode order) from `networkshared.h`, `sv_main.h`, `sv_master.cpp`, and `gamemode_enums.h` of the Zandronum source.
- Checked live on 2026-11-16: `master.zandronum.com` listed 788 servers, 733 answered.

## Cube engine query and master (`packages/rehlsw_core/lib/src/query/cube.dart`, `packages/rehlsw_core/lib/src/masters/tcp_masters.dart`)
- Info and extinfo layout, game mode order, and master mode numbers from `server.cpp`, `extinfo.h`, and `fpsgame/game.h` of Sauerbraten (zlib license), with no code copied.
- Master: TCP `list` on `sauerbraten.org:28787`, lines `addserver IP PORT`. Checked live on 2026-11-24: 40+ servers listed, all answered the info query.

## OpenTTD query and Game Coordinator (`packages/rehlsw_core/lib/src/query/openttd.dart`, `packages/rehlsw_core/lib/src/masters/tcp_masters.dart`)
- Packet layout (game info versions 1 to 7, TCP game info 6/7, UDP find 0/1, Game Coordinator listing 4/5) from `game_info.cpp`, `tcp_game.h`, `udp.h`, and `tcp_coordinator.h` of the OpenTTD source (GPL v2), layout only with no code copied.
- Checked live on 2026-11-24: `coordinator.openttd.org` listed 294 servers, 6 with an address and 288 by invite code only. Downloads: `cdn.openttd.org`, checksums verified from the files and `manifest.yaml` (OpenTTD 16.0, OpenGFX 8.0, OpenSFX 1.0.3, OpenMSX 0.4.2).

## Odamex query and master (`packages/rehlsw_core/lib/src/masters/quake_masters.dart`, `packages/rehlsw_core/lib/src/query/odamex.dart`)
- Request and answer layout verified against `master1.odamex.net` and 40 live servers (no source copied).

## Icons of OpenRA, OpenTTD, Sauerbraten, World of Padman (`assets/icons/games`)
- `openra_ra`, `openra_cnc`, `openra_d2k`: `packaging/artwork/*_16x16.png` from https://github.com/OpenRA/OpenRA (GPL v3). `openttd`: `media/openttd.16.png` from https://github.com/OpenTTD/OpenTTD (GPL v2).
- `sauerbraten`: `src/vcpp/cube2.ico` (48x48, scaled to 16x16) from https://sourceforge.net/p/sauerbraten/code/ (zlib license of the engine). `padman`: `XTRAS/wop.ico` 16x16 frame from https://github.com/PadWorld-Entertainment/worldofpadman (game data licenses differ, icon used as a game label).

## Icons of free standalone games (`assets/icons/games`)
Taken from each game's own files, using the 16x16 frame where available or scaling down the largest frame once with Lanczos resampling. Rights and licenses belong to each project.
- `openarena`: 16x16 icon resource of `openarena.exe` in `openarena-0.8.8.zip` (https://download.tuxfamily.org/openarena/rel/088/, official release, engine GPL v2).
- `smokinguns`: 16x16 icon resource of `smokinguns.exe` in `Smokin_Guns_1.1.zip` (https://www.smokin-guns.org/downloads, engine GPL v2, game data under the Smokin' Guns terms).
- `q3rally`: 16x16 frame of `engine/misc/q3r_icon.ico` from https://github.com/Q3Rally-Team/q3rally (engine GPL v2 or later).
- `unvanquished`: 16x16 frame of `src/engine/sys/windows-resource/unvanquished.ico` from https://github.com/DaemonEngine/Daemon (BSD-3-Clause, `LICENSE.txt`), matching the icon of `daemon.exe` in `unvanquished_0.56.2.zip`.
- `alienarena`: `Tools/Logos/alien-arena.ico` from https://github.com/alienarena/alienarena (256x256, scaled to 16x16), excluded from AGPL-3.0 under the game icon exception.
- `assaultcube`: 16x16 frame of `docs/images/favicon.ico` inside `AssaultCube_v1.3.0.2_LockdownEdition.exe` (https://github.com/assaultcube/AC/releases/tag/v1.3.0.2), extracted statically without running the installer.
- `redeclipse`: 16x16 frame of `src/redeclipse.ico` in `redeclipse_2.0.0_win.zip` (https://github.com/redeclipse/base/releases/tag/v2.0.0).
- `teeworlds`: 16x16 frame of `other/icons/teeworlds.ico` from https://github.com/teeworlds/teeworlds (zlib license).
- NetQuake uses the Quake icon (`q1` in `_icons.yml`).

## Game icons from Steam (`assets/icons/games`)
- Age of Chivalry, Dino D-Day, Dystopia, Empires, Fortress Forever, Nuclear Dawn, Pirates Vikings and Knights II, Synergy: community icon of the Steam app (32x32 from Steam CDN), scaled to 16x16.
- Jedi Knight: Jedi Academy (Steam app 6020), QuakeWorld (Steam app 2310), WARDOGS (Steam app 1867240), No More Room in Hell (Steam app 224260), and Automobilista 2 (Steam app 1066890): community icon of the Steam app, scaled to 16x16.

## Client downloads and optional game extras
- Quake shareware data (`id1/pak0.pak`, episode 1) for ezQuake: loaded from release asset `qsw106.zip` of the nQuake distfiles repository (unchanged shareware 1.06 package). Only `id1/pak0.pak` is extracted (size 18689235, SHA-256 `35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af`).
- nQuake extras for ezQuake (optional): release zips (`gpl`, `non-gpl`, `textures`, `addon-textures`, `addon-fortress`, `addon-clanarena`) of the nQuake distfiles repository, each SHA-256 verified. Data files only: executables, libraries, scripts, and shortcuts are skipped, and the client comes from the official ezQuake release.
- Community maps for QuakeWorld (optional): release zip `sv-maps` of the nQuake distfiles repository (403 files in `qw/maps`). HUDs (`cfg/hud_*.cfg` inside `ezquake.pk3`) and 8 sample configs (`ezquake/configs/samples`) come from the nQuake `gpl` package.
- unezQuake (optional client of QuakeWorld): release zip from https://github.com/dusty-qw/unezquake (ezQuake fork, GPL v2), SHA-256 verified. Downloaded at install time and not bundled.
- CNQ3 and CPMA (optional client of Quake 3): `cnq3-1.53.zip` (engine, GPL v2, https://bitbucket.org/CPMADevs/cnq3), `cpma-1.53-nomaps.zip` (free closed-source mod), and `cpma-mappack-full.zip` (38 maps) from https://playmorepromode.com/downloads, pinned by SHA-256 (sizes 3519280, 16946806, 122543145). Downloaded at install time. Original Quake 3 data (`pak0` to `pak8`) stays the user's own copy alongside ioquake3 patch data behind its license.
- DeFRaG (optional mod of Quake 3): `defrag_1.91.31.zip` from https://q3defrag.org/files/defrag/ (also linked from https://defrag.racing/downloads), pinned by SHA-256 (size 4029595). Downloaded at install time.
- oDFe (optional client of Quake 3, `quake3.yml`): manual-only link (`manual: yes`) to https://github.com/Defrag-racing/oDFe/releases (GPL v2, DeFRaG engine on Quake3e). Rolling builds are not pinned or downloaded automatically.
- ioquakezero (client of Quake Live, `quakelive.yml`): manual-only link (`manual: yes`) to https://github.com/foressssst/quakezero/releases (GPL v2, open-source Quake Live engine on ioquake3). Releases ship setup programs rather than portable zips, so reHLSW links to GitHub releases for manual download. Quake Live data (`pak00.pk3`) stays the user's own Steam copy.
- CoD2x 1.4.6.8 Windows opt-in overlay (`packages/rehlsw_core/lib/src/library/cod2x_assets.dart`, downloaded directly from official GitHub Releases only after explicit user consent, never bundled or mirrored):
  - `CoD2x_1.4.6.8_windows.zip` from https://github.com/callofduty2x/CoD2x/releases/tag/v1.4.6.8 (2577745 bytes, SHA-256 `c33f52037e67eaa948746a93967d27d8c70ab58623abab48d07803600a6a8555`).
  - Only the proxy `mss32.dll` is extracted and installed (6206990 bytes, SHA-256 `b994ae0ee542490bb16f28a217c4914da7fdea413232d4e43d1e28ff46917cac`). The user's own verified Stock 1.3 Miles `mss32.dll` (370688 bytes, SHA-256 `7855b8fbae917cb8449f2d4361ab61b5ecec4df0a11130d797cb0aa99b4260ea`) is backed up to `mss32_original.dll` for reversible removal. CoD2x's built-in updater (`master.cod2x.me/api/updater/check`) may update `mss32.dll` in place on launch outside reHLSW download verification (disclosed before installation).
- CoD4X 21.8 Windows opt-in overlay (`packages/rehlsw_core/lib/src/library/cod4x_assets.dart`, downloaded directly from official GitHub Releases only after explicit user consent, never bundled or mirrored):
  - `mss32.dll` from https://github.com/callofduty4x/CoD4x-mss (tag `1.0.2`, MIT, 87040 bytes, SHA-256 `58c1fd0ccfd27b88675375232d3ae3a45a55f3d18b2c210d0d3c20f7854c08c5`)
  - `launcher.dll` from https://github.com/callofduty4x/CoD4x-launcher (tag `1.1.3`, MIT, 2165248 bytes, SHA-256 `61b43581397d7be1b6002cc37fae5d4ed12e88e037550c7053db312a5a342c08`)
  - `cod4x_021.dll` (2844160 bytes, SHA-256 `f92e9480abc882d39fff35367ca5a2baffca2d70a69ebb2f64e4f1e3bb041908`), `jcod4x_00.iwd` (860805 bytes, SHA-256 `8188b0bedb08aebbd51aad023ed6bb8a0e9fb996d682ae5c787407bfb66e3733`), `cod4x_ambfix.ff` (496286 bytes, SHA-256 `a94db0826dbfeca936209bf3b43c2eab6ff6f3480a86ecb9a4e76c766b70eacd`), `cod4x_patch.ff` (26284 bytes, SHA-256 `e55cd5dfe89833b80ca4b37c0ca6f18c0056fcac9d97eb08003307c55645e71d`), and `cod4x_patchv2.ff` (550611 bytes, SHA-256 `02a834ca1c1278ec9bd2113f402850454f5c39aa787603dc5132cbb114fda01a`) from https://github.com/callofduty4x/CoD4x_Client_pub (tag `21.8`, Activision license reference + MIT disclaimer).
  - Hard exclusions: `core` (proprietary `iw3mp.exe`), `mss` (proprietary `miles32.dll`), Activision 1.6/1.7 patches, PunkBuster DLLs, and EXE/script installers. CoD4X's `launcher.dll` includes its own updater and may replace `iw3mp.exe` on first launch outside reHLSW verification (disclosed before installation, with original `iw3mp.exe` and `miles32.dll` backups kept for reversible removal).

## Repository assets and tables
- Packet layouts of the All-Seeing Eye and native query families: GameStat (2004, MIT) and archived `int64.org` protocol documentation. MIT notice in `LICENSES/THIRD-PARTY-NOTICES.md`.
- `data/gamespy-names.json` (GameSpy game name to game title, about 3000 entries): derived from Luigi Auriemma's `gslist` (`aluigi.org`, GPL-2.0-or-later, full texts in `LICENSES/GPL-2.0.txt` and `LICENSES/GPL-3.0.txt`).
- `data/port-hints.json` (port to probe order): generated from historical probe data.
- Join templates, RCON command tables, mod names, and match rules in `data/games/_*.yml`: maintained as plain YAML definitions in this repository.
- Pixel fonts (`app/fonts/px-tahoma-{10,11,13}{,-bold}.ttf`, built by `tools/fonts/atlas2ttf.py` from `tools/fonts/tahoma-atlas.json`): FreeType rasters of Wine Tahoma (Copyright (c) 2004 Larry Snyder, GNU LGPL-2.1-or-later, based on Bitstream Vera Sans, Copyright (c) 2003 Bitstream, Inc.), with synthetic 1 px horizontal doubling for bold. Full license texts ship in `LICENSES/LGPL-2.1.txt`, `LICENSES/LGPL-3.0.txt`, and `LICENSES/Bitstream-Vera.txt`.
- UI themes (`reHLSW Dark` and `Bright`, `reHLSW Retro Dark` and `Bright`, and `2003 Original`): drawn procedurally in Flutter/Dart without legacy client skin PNGs or Windows GDI bitmap fonts.
- Game icons (`assets/icons/games/`, shipped in `data/shipped/icons/games/`): open-source and Steam icon entries are recorded above. Remaining third-party game and mod icons remain the property of their respective owners and are excluded from the GNU AGPL-3.0 grant (see `LICENSES/THIRD-PARTY-NOTICES.md`).

## Server list import test fixtures
- `packages/rehlsw_core/test/fixtures/old_lists/*.sl32|.sl33`: binary server list test fixtures (official list sample, empty LAN list, custom list of a local test server), used only by unit tests for legacy list import.

## Savage query, Battlefield 2 RCON, PunkBuster UCON
- Savage (`packages/rehlsw_core/lib/src/query/savage.dart`): request `9E 4C 23 00 00 CE`, answer type `CF`, items split by `FF` and `FE`. Verified against 12 public Savage DRX servers listed by https://savagedrx.com/api/server/online (read-only, one query each), including embedded NUL bytes inside values. Golden cases `savage-info`, `savage-clan-colours`, and `real-savage` use captured public server answers with server names and addresses anonymized.
- Battlefield 2 RCON (`packages/rehlsw_core/lib/src/rcon/rcon_client_bf.dart`): seed line, MD5 login, `02` and `04` framing, plus `exec` and map commands verified against `admin/default.py` on a local Battlefield 2 1.5 server (`lanlords/bf2` image).
- PunkBuster UCON (`packages/rehlsw_core/lib/src/rcon/pb_ucon.dart`): MD5 start words, MT19937 key stream, and packet layout verified against a local PunkBuster v1.458 server (Battlefield Vietnam 1.21). Hand-case packets in `test/rcon_test.dart` come from that local server.

## Color presets
- `app/lib/theme/colour_model.dart`: color palettes inspired by 20 public editor color schemes (including GitHub, Tokyo Night, Catppuccin, Dracula, Gruvbox, Solarized, Nord, Everforest, Rose Pine, One Dark, Ayu, and Paper), with regression test values in `app/test/colour_model_test.dart`.

## Community masters of classic games (`packages/rehlsw_core/lib/src/masters/old_masters.dart`)
- PowerServer (Operation Flashpoint: Resistance): request keys, enctype 3 answer layout, and enctype 2 validate step from https://github.com/Poweruser/PowerServer (`QueryConnection.java`, `OFPMonitorEncoder.java`, `GamespyValidation.java`), and master host `master.ofpisnotdead.com` from the OFPMonitor wiki. Layout only, no code copied. Checked live: 22 servers listed, 20 answered.
- AvP2 Master Server Patch: host `master.avp2msp.com`, port 28900, request `002` `01` + 16 random bytes, 16-byte key (`0xCB3C6`, `0x388B9`, `0x1B66D89`, `0x9E2B7F`), and 5 XOR steps inspected statically from the client shell DLL inside `AVP2P5.REZ` of `avp2smsinstall_2.4.zip` (https://avpunknown.com/avp2master/msp/). Checked live: 94 servers listed, 94 answered.
- W3D Hub list `https://gsh.w3dhub.com/listings/getAll/v2?statusLevel=2`: endpoint and field names from https://github.com/cyberarm/androidrenegadeserverlist (`AppSync.java`). Checked live: 24 Renegade servers.
- Wardog Servers (`https://api.wardogservers.com/v1/snapshot` and `https://api.wardogservers.com/v1/servers/{serverId}`, https://wardogservers.com, Discord https://discord.gg/ER5bkkm7ba) by `@xcausxn`: public read-only WARDOGS server snapshot and on-click server details API (community and official servers, region, map, weather/sky, and server attributes). Checked live on 2026-12-23: 583 servers (431 community, 152 official).
- WARDOGS Server List (`https://wardogserverlist.com/join?key=...`, https://wardogserverlist.com) by `@inch`: browser-based WARDOGS Steam lobby join links (`id|<serverId>` for community servers and `inst|<id>` for official servers, documented in `https://wardogserverlist.com/openapi.json`), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/).

## Legacy code page tables (`packages/rehlsw_core/lib/src/common/legacy_tables.g.dart`)
- Character mappings of GBK, CP949, CP932, CP950, Windows-1251, and Windows-1252: generated pair by pair by `tools/core/legacy_tables.py` from Python 3.11.9 codecs (`gbk`, `cp949`, `cp932`, `cp950`, `cp1251`, `cp1252`), omitting private-use mappings of CP949, CP932, and CP950.
- Character frequency ranks (256 most frequent, then 1024, Korean 512): `GB2312_CHAR_TO_FREQ_ORDER`, `EUCKR_CHAR_TO_FREQ_ORDER`, `JIS_CHAR_TO_FREQ_ORDER`, and `BIG5_CHAR_TO_FREQ_ORDER` from chardet 5.1.0 (LGPL-2.1-or-later, Mozilla universal charset detector, Big5 ranks by Taiwan's Mandarin Promotion Council). Only threshold membership is stored, not the raw ranks.

## Game data probe notes
Probe results, dates, and source pointers collected while maintaining `data/games`, `data/gamedownloader`, and `data/redist`:

- `games/_icons.yml`, `netquake: q1`: Quake engine games inherit their parent icon (`GameIcons.parentOf`). NetQuake uses Quake, Halo CE uses Halo.
- `games/alienarena.yml`, `steam: 629540`: Alien Arena: Warriors of Mars is free on Steam (`alienarena.org` only offers a ClickOnce updater on Windows).
- `games/alienarena.yml`, `folders: arena`: matches live servers (13 of 13 on 2026-12-02) so Quake 2 LAN servers on 27910 stay Quake 2.
- `games/assaultcube.yml`, `masters: cubem:ms.cubers.net/28760`: probed 2026-12-02 (53 listed, 53 answered).
- `games/assaultcube.yml`, `connect: ['assaultcube://<CONNECTADDRPORT>/?password=<PASSWORD>']`: from `source/src/main.cpp` `connectprotocol`.
- `games/battlefront.yml`, `identify:`: live GameSpy 3 answers omit `gamename`.
- `games/battlefront2.yml`, `identify:`: live GameSpy 3 answers omit `gamename`, and only Battlefront II sends `herounlock`.
- `games/blackmesa.yml`, `folders: bms`: game folder of Web API rows, queried on community masters with the app.
- `games/callofduty.yml`, `- codmaster.activision.com:20510/6`: probed 2026-12-01 (69 servers of 1.5).
- `games/callofduty.yml`, `- master.cod.pm:20510/1`: probed 2026-12-02 (4 servers absent from Activision master).
- `games/callofduty.yml`, `- gamename: main`: 1.1 to 1.5 CoDExtended servers (probed 2026-12-02: 22 of 123).
- `games/callofduty2.yml`, `- cod2master.activision.com:20710/120`: probed 2026-12-01 (131 servers).
- `games/callofduty2.yml`, `- master.cod.pm:20710/118`: probed 2026-12-02 (11 servers absent from Activision master).
- `games/callofduty2.yml`, `- master.cod2x.me:20710/120`: CoD2x community master server (protocols 115, 117, 118, 119, 120).
- `games/callofduty4.yml`, `- cod4master.activision.com:20810/1`: probed 2026-12-01.
- `games/callofduty4.yml`, `- master.cod.pm:20810/6`: probed 2026-12-02 (19 servers absent from Activision master).
- `games/callofduty4.yml`, `- ki: .*`: `getinfo` answers of CoD4 X servers that ignore `getstatus` (probed 2026-12-02).
- `games/callofduty4.yml`, `modes:`: `g_gametype` from live CoD4 X 1.8 servers (2026-12-02).
- `games/callofduty_uo.yml`, `- coduomaster.activision.com:20610/22`: probed 2026-12-01 (175 servers).
- `games/callofduty_uo.yml`, `- master.cod.pm:20610/22`: probed 2026-12-02 (9 servers absent from Activision master).
- `games/callofduty_uo.yml`, `- gamename: Call\ of\ Duty`: UO 1.41 and 1.51 servers sending it (probed 2026-12-02: 4 of 167).
- `games/callofduty_uo.yml`, `modes:`: `g_gametype` from live 1.51 servers (2026-12-02).
- `games/counterstrike_go.yml`, `masters: valve:appid=4465480`: legacy CS:GO servers answer with app 4465480 (2026-12-02: 149 on gs4u under 730, 60676 Web API rows).
- `games/crysis.yml`, `masters: crymp`: CryMP list (probed 2026-12-02: 14 servers).
- `games/doom3.yml`, `- gamename: baseDOOM-1`: dhewm3 servers.
- `games/eliteforce.yml`, `- master.stvef.org:27953/24`: probed 2026-12-01 (about 50 servers).
- `games/eliteforce.yml`, `- com_gamename: EliteForce`: Lilium Voyager and cMod servers (probed 2026-12-01).
- `games/fear.yml`, `identify:`: live GameSpy 3 answers identify it only in `gsgamename`.
- `games/halo.yml`, `masters: gs2:halor:e4Rd9J`: Halo PC on `hosthpc.com` (probed 2026-12-02: 81 listed, 73 answered).
- `games/haloce.yml`, `masters: gs2:halom:e4Rd9J`: `hosthpc.com` (probed 2026-12-02: 205 listed).
- `games/insurgency.yml`, `folders: insurgency`: game folder of Web API rows, queried on community masters with the app.
- `games/jediacademy.yml`, `- master.jkhub.org:29060/25`: probed 2026-12-01 (1.00).
- `games/jediacademy.yml`, `- master.jk2mv.org:29060/26`: probed 2026-12-02 (7 servers absent from `master.jkhub.org`).
- `games/jediknight2.yml`, `- master.jk2mv.org:28060/15`: 1.02 and 1.03 (probed 2026-12-01: 23 servers).
- `games/killingfloor2.yml`, `query-ports: +19238, +10, +1`: community masters list the game port. Web API 2026-12-02: +19238 (46%), +10 (16%), +1 (12%).
- `games/killingfloor2.yml`, `folders: kf2`: game folder of Web API rows, queried on community masters with the app.
- `games/neverwinter.yml`, `neverwinter2.yml`, `neverwinter_ee.yml`, `identify:`: reader distinguishes Neverwinter Nights, Neverwinter Nights 2, and Enhanced Edition from the answer fields on LAN.
- `games/nexuiz.yml`, `- dpmaster.deathmask.net:27950/Nexuiz 3`: probed 2026-12-01 (16 servers).
- `games/odamex.yml`, `connect: [-connect, <CONNECTADDRPORT>, <PASSWORD>]`: `cl_main.cpp`: `-connect ADDRESS PASSWORD`.
- `games/openttd.yml`, `password: [-p, <PASSWORD>]`: `openttd.cpp`: `-p password`.
- `games/openttd.yml`, `connect: [-n, <CONNECTADDRPORT>]`: two arguments because `getoptdata.cpp` consumes the rest of a single argument including spaces.
- `games/padman.yml`, `- master.worldofpadman.com:27955/WorldofPadman 71`: probed 2026-12-01.
- `games/painkiller.yml`, `lan-ports: 3455`: default query port on live servers (2026-12-02).
- `games/painkiller.yml`, `identify:`: live GameSpy 3 answers omit `gamename`, and only Painkiller sends `PKTVProxy`.
- `games/projectzomboid.yml`, `folders: zomboid`: game folder of Web API rows, queried on community masters with the app.
- `games/quake2.yml`, `lan-ports: 27910-27915`: scans consecutive ports for additional local servers.
- `games/quake3.yml`, `- com_gamename: Quake3Arena`: Excessive Plus servers.
- `games/quake4.yml`, `- master.quakehub.net:27650`: probed 2026-12-02 (19 servers, all Quake 4, while `q4master.idsoftware.com` lists none).
- `games/quakelive.yml`, `folders: baseq3`: game folder of Web API rows, queried on community masters with the app.
- `games/quakeworld.yml`, `lan-ports: 27500-27505`: scans consecutive ports for additional local servers.
- `games/quakeworld.yml`, `- master.quakeworld.nu:27000`: probed 2026-12-02 (306 servers).
- `games/redeclipse.yml`, `masters: cubem:play.redeclipse.net/28800`: probed 2026-12-02 (13 listed, 13 answered).
- `games/redeclipse.yml`, `connect: ['-xconnect <CONNECTIP> <CONNECTPORT> <PASSWORD>']`: `src/engine/client.cpp` (`connect NAME PORT PASSWORD`, `-x` runs it as a script).
- `games/risingstorm2.yml`, `query-ports: +10, +19238, +1`: community masters list the game port. Web API 2026-12-02: +10 (48%), +19238 (33%), +1 (9%).
- `games/risingstorm2.yml`, `folders: RS2`: game folder of Web API rows, queried on community masters with the app.
- `games/rtcw.yml`, `- wolfmaster.idsoftware.com:27950/57`: probed 2026-12-01 (64 servers of 1.0).
- `games/sandstorm.yml`, `query-ports: +29, +1, +30`: community masters list the game port. Web API 2026-12-02: +29 (47%), +1 (20%), +30 (5%).
- `games/sandstorm.yml`, `folders: sandstorm`: game folder of Web API rows, queried on community masters with the app.
- `games/sauerbraten.yml`, `connect: ['-xconnect <CONNECTIP> <CONNECTPORT> <PASSWORD>']`: `main.cpp` (`-x` runs the rest as a script) and `client.cpp` (`connect NAME PORT PASSWORD`).
- `games/soldierfortune2.yml`, `- master.1fxmod.org:20110/2004`: probed 2026-12-01 (92 servers across the three protocols).
- `games/soldierfortune2.yml`, `modes:`: `g_gametype` values from public 1.00 to 1.03 servers (2026-12-02).
- `games/swat4.yml`, `lan-ports: 10481`: default query port on live servers (2026-12-02).
- `games/teeworlds.yml`, `masters: ddnet`: DDNet list includes Teeworlds 0.6 and 0.7 servers (probed 2026-12-02: 1395).
- `games/teeworlds.yml`, `password: ['password <PASSWORD>']`: `src/engine/shared/console.cpp` (each argument is one console line).
- `games/tremulous.yml`, `- master.tremulous.net:30700/70`: probed 2026-12-01 (1.2 beta).
- `games/tribes2.yml`, `masters: t2m:master.tribesnext.com`: TribesNext list (probed 2026-12-02: 24 listed, 23 answered).
- `games/unreal.yml`, `download: https://github.com/OldUnreal/FullGameInstallers/releases/tag/windows-game-installers`: official OldUnreal full game installer release page.
- `games/unreal.yml`, `lan-ports: 7778`: default query port on live servers (2026-12-02).
- `games/vietcong.yml`, `lan-ports: 15425`: default query port on live servers (2026-12-02).
- `games/vietcong2.yml`, `lan-ports: 19967`: default query port on live servers (2026-12-02).
- `games/wolfenstein_et.yml`, `- etmaster.idsoftware.com:27950/82`: probed 2026-12-01 (2.55).
- `games/wolfenstein_et.yml`, `- master0.etmaster.net:27950/84`: probed 2026-12-02 (176 servers).
- `games/xonotic.yml`, `modes:`: first `qcstatus` field from public servers (2026-12-02).
- `gamedownloader/quake3.yml`: CNQ3 1.53 zip from `playmorepromode.com` contains Windows and Linux x64 clients, starts with `pak0` to `pak8` in `baseq3`, and runs CPMA unless configured otherwise. DeFRaG 1.91.31 from `q3defrag.org` unpacks to `defrag/` and requires Quake 3 1.27+ with `+set fs_game defrag`. oDFe is listed as a manual download link (`manual: yes`) to GitHub releases because its `latest` tag is a rolling build.
- `gamedownloader/quakelive.yml`: ioquakezero is listed as a manual download link (`manual: yes`) to GitHub releases. The engine locates `pak00.pk3` from the user's Steam Quake Live install.
- `gamedownloader/quakeworld.yml`: unezQuake is an ezQuake fork with the same folders (`ezquake/`, `qw/`, `id1/`) and consistent binary name across releases.
- `gamedownloader/rtcw.yml`: `main/wolfconfig_mp.cfg` is read on first start, then the game maintains its own copy.
- `gamedownloader/valve_hl.yml`: Xash3D FWGS continuous releases publish `.7z` archives rather than supported zip/tar formats, so Windows download is linked manually.
- `redist/redist.yml`: DirectX 9.0c redistributable pin computed from the official file, Authenticode signer verified (`Microsoft Corporation`).

## Launch parameter lists (`data/games`)
- Valve engines: Valve Developer Community command-line options documentation for Source, GoldSrc, and Source 2, plus `game/client/in_mouse.cpp` from https://github.com/ValveSoftware/source-sdk-2013 for `-useforcedmparms`, `-noforcemaccel`, and `-noforcemspd`.
- Other engine launch lists verified against the sources of ezQuake (`QW-Group/ezquake-source`), ioquake3 (`ioquake/ioq3`), Quake III Arena 1.32 and Enemy Territory (`id-Software`), iortcw, dhewm3, and OpenMoHAA (`cl_playintro`), plus the pak check of ioquake3 and Quake3e (`qcommon/files.c`). No code copied.

## Offline GeoIP and country flags
- `data/geo/geoip.rgeo.gz`: modified binary conversion (RGEO v2) of DB-IP Country Lite ([IP Geolocation by DB-IP](https://db-ip.com), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)) for offline IP-to-country lookup with no external network requests.
- `tools/update_geoip.dart`: helper script that compiles a DB-IP Country Lite CSV (or `.csv.gz`) or converts an existing `.rgeo` / `.rgeo.gz` file into compressed RGEO v2 (`data/geo/geoip.rgeo.gz`) and spot-checks sample IPs.
- `assets/icons/flags_atlas.png` and `assets/icons/flags_atlas.json`: local 3:2 country flag sprite atlas (24x16 tiles, 16 columns) built from [Country Flags](https://github.com/hampusborgos/country-flags) (Public Domain).

## Client pin updates and added open-source clients (2026-12-24, `data/gamedownloader/`)
All archives below were downloaded once to temporary storage, hashed with SHA-256, checked for archive layout and executable paths, and deleted immediately.
- OpenTTD 16.0 (`openttd.yml`, GPL v2, `cdn.openttd.org/openttd-releases/16.0/`): `openttd-16.0-windows-win64.zip` (11807788 bytes) and `openttd-16.0-linux-generic-amd64.tar.xz` (24123900 bytes), matching `manifest.yaml`.
- DDNet 20.3 (`teeworlds.yml`, zlib, `ddnet.org/downloads/`): `DDNet-20.3-win64.zip` (63859414 bytes) and `DDNet-20.3-linux_x86_64.tar.xz` (46164876 bytes).
- Yamagi Quake II 8.81 (`quake2.yml`, GPL v2, `deponie.yamagi.org/quake2/windows/`): `quake2-8.81.zip` (6985649 bytes).
- Yamagi Quake II Remaster 8.71RR17 (`quake2.yml`, GPL v2, `https://github.com/yquake2/yquake2remaster`): `yquake2remaster-win64-8.71RR17.tar.gz` (8231370 bytes), requires user Quake II Rerelease data.
- AQtion v1.3.8 (`quake2.yml`, GPL v2, `https://github.com/actionquake/distrib`): `aqtion-v1.3.8-windows-x86_64.zip` (500756763 bytes) and `aqtion-v1.3.8-linux-x86_64.zip` (500765533 bytes), standalone Action Quake 2 distribution on Q2PRO.
- neoRTCW 1.1.0 (`rtcw.yml`, GPL v3, `https://github.com/klaussilveira/neortcw`): `iortcw-1.1.0-windows-x86_64.zip` (9725962 bytes) and `iortcw-1.1.0-linux-x86_64.tar.gz` (9354026 bytes).
- UZDoom 5.0.4 (`doom.yml`, `https://github.com/UZDoom/UZDoom`): `Windows-UZDoom-Release-x86_64.zip` (29655758 bytes) and `Linux-UZDoom-Release-x86_64.AppImage` (40454648 bytes). Archived GZDoom (`g4.14.2`, repo archived 2026-12-12) removed from `doom.yml`.
- Q3Rally v0.9.1 (`q3rally.yml`, GPL v2, `https://github.com/Q3Rally-Team/q3rally`): `Q3Rally-v0.9.1-windows-x86_64.zip` (427371676 bytes) and `Q3Rally-v0.9.1-linux-x86_64.zip` (425339631 bytes).
- vkQuake 1.38.0 (`netquake.yml`, GPL v2, `https://github.com/Novum/vkQuake`): `vkQuake-1.38.0_windows_x64.zip` (7745822 bytes) and `vkQuake-1.38.0-x86_64.AppImage` (15682040 bytes).
- QSS-M 1.7.0 (`netquake.yml`, GPL v2, `https://github.com/timbergeron/QSS-M`): `QSS-M_v1.7.0_win64.zip` (12311379 bytes) and `QSS-M_v1.7.0_linux64.zip` (9963320 bytes).
- GrangerHub Tremulous v1.3.0-alpha.0.15.2 (`tremulous.yml`, GPL code and CC BY-SA 2.5 media, `https://github.com/GrangerHub/tremulous`): `tremulous-v1.3.0-alpha.0.15.2-Windows32.zip` (146190757 bytes) and `tremulous-v1.3.0-alpha.0.15.2-Linux64.zip` (143329793 bytes).
- Serious Sam Classics Patch 1.10 (`serioussam.yml`, GPL v2, `https://github.com/SamClassicPatch/SuperProject`): `TSE1.07_2026_10_25.zip` (11038289 bytes) and `TFE1.05_2026_10_25.zip` (10784879 bytes), requires user Serious Sam Classic install (Steam or GOG).
- OpenRA Combined Arms 1.10 (`openra_ca.yml`, GPL v3, `https://github.com/Inq8/CAmod`): `CombinedArms-1.10-x64-winportable.zip` (237478661 bytes) and `CombinedArms-1.10-x86_64.AppImage` (227215864 bytes). Master: `openra:ca` on `master.openra.net` (45 live servers checked 2026-12-24). Icon: `packaging/artwork/icon_16x16.png` from `Inq8/CAmod` (GPL-3.0).
- OpenHV 20250725 (`openra_hv.yml`, GPL v3, `https://github.com/OpenHV/OpenHV`): `OpenHV-20250725-x64-winportable.zip` (151927007 bytes) and `OpenHV-20250725-x86_64.AppImage` (144714232 bytes). Master: `openra:hv` on `master.openra.net` (8 live servers checked 2026-12-24). Icon: `packaging/artwork/icon_32x32.png` from `OpenHV/OpenHV` scaled to 16x16 (GPL-3.0).
- Space Station 14 Launcher v0.41.1 (`ss14.yml`, MIT, `https://github.com/space-wizards/SS14.Launcher`): `SS14.Launcher_Windows.zip` (85785285 bytes) and `SS14.Launcher_Linux.zip` (104032473 bytes). Master: `https://hub.spacestation14.com/api/servers` (183 live servers checked 2026-12-24). Icon: 16x16 frame of `SS14.Launcher/Assets/icon.ico` from `space-wizards/SS14.Launcher` (MIT).
- Luanti 5.18.1 (`luanti.yml`, LGPL-2.1-or-later, `https://github.com/luanti-org/luanti`): `luanti-5.18.1-win64.zip` (17822232 bytes), with a Linux manual link to GitHub releases and Flatpak. Master: `https://servers.luanti.org/list` (421 live servers checked 2026-12-24). Icon: `misc/luanti-icon-24x24.png` from `luanti-org/luanti` scaled to 16x16 (CC-BY-SA-3.0).
- OpenRCT2 v0.5.8 (`openrct2.yml`, GPL v3, `https://github.com/OpenRCT2/OpenRCT2`): `OpenRCT2-v0.5.8-windows-portable-x64.zip` (82365389 bytes) and `OpenRCT2-v0.5.8-linux-x86_64.AppImage` (113478136 bytes), matching `OpenRCT2-v0.5.8-sha256sums.txt`. Requires RollerCoaster Tycoon 2 data. Master: `https://servers.openrct2.io/` with `Accept: application/json` (95 live servers checked 2026-12-24). Icon: `resources/logo/icon_x16.png` from `OpenRCT2/OpenRCT2` (GPL-3.0).
