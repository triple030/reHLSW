# Third party notices

reHLSW is licensed under the GNU Affero General Public License, version 3 or later (`LICENSE.txt`), Copyright (C) 2026 reHLSW authors. It contains or uses the third-party components below under their own licenses. Origins of data tables: `docs/reference/DATA-ORIGINS.md`.

Third-party game and mod icons are not covered by the GNU AGPL-3.0 license grant: see "Third-party material not covered by AGPL-3.0" below.

## Runtime (inside the program folder)
| Part | License | Copyright / Authors | Where |
|---|---|---|---|
| Flutter engine and framework (3.50.1), Dart runtime (3.14.0), and their parts (Skia, HarfBuzz, ICU, ANGLE, FreeType, zlib, libpng, BoringSSL, and others) | BSD-3-Clause and per-component licenses | Google, The Flutter Authors, Dart project authors, and respective authors | Full texts in `data/flutter_assets/NOTICES.Z` (gzip) |
| Dart and Flutter packages: `characters` 1.4.1, `collection` 1.19.1, `convert` 3.1.2, `crypto` 3.0.8, `ffi` 2.2.0, `listen` 1.0.1, `meta` 1.19.0, `path` 1.9.1, `typed_data` 1.4.0, `vector_math` 2.4.3 | BSD-3-Clause | Dart project authors and The Flutter Authors | Full texts in `data/flutter_assets/NOTICES.Z` |
| `material_color_utilities` 0.13.0 | Apache-2.0 | Google / Material Foundation | Full text in `data/flutter_assets/NOTICES.Z` |
| `archive` 4.7.1 | MIT | Copyright (c) 2013-2021 Brendan Duncan | Full text in `data/flutter_assets/NOTICES.Z` |
| `posix` 6.5.4 | MIT | Copyright (c) 2020 Brett Sutton | Full text in `data/flutter_assets/NOTICES.Z` |
| `pointycastle` 4.0.0 | MIT | Copyright (c) 2000-2019 The Legion of the Bouncy Castle Inc. and pointycastle authors | Full text in `data/flutter_assets/NOTICES.Z` |

## Packaging
| Part | License | Source | How used |
|---|---|---|---|
| Inno Setup 6.4.1 (Windows installer stub in `rehlsw-<version>-setup.exe`) | Inno Setup License | Jordan Russell and Martijn Laan (https://jrsoftware.org/isinfo.php) | Builds the Windows installer (`tools/app/installer.iss`), not bundled in portable archives |

## Code and tables in this repository
| Part | License | Copyright | Source |
|---|---|---|---|
| Zandronum Huffman tree and protocol constants (`packages/rehlsw_core/lib/src/query/zandronum.dart`) | MIT (`LICENSES/MIT.txt`) | Copyright 2009 Timothy Landers | Zandronum source (`huffman.cpp`, `huffcodec.cpp`) |
| GameSpy enctypeX list decoder (ported to Dart in `packages/rehlsw_core/lib/src/masters/gamespy2_masters.dart`) | GPL-2.0-or-later (`LICENSES/GPL-2.0.txt`, `LICENSES/GPL-3.0.txt`) | Copyright 2008-2012 Luigi Auriemma | GS enctypeX servers list decoder 0.1.3b, aluigi.org |
| GameSpy game name table (`data/gamespy-names.json`) | GPL-2.0-or-later (`LICENSES/GPL-2.0.txt`, `LICENSES/GPL-3.0.txt`) | Luigi Auriemma | `gslist`, aluigi.org |
| All-Seeing Eye and native query protocol layout references | MIT (reference documentation, `LICENSES/MIT.txt`) | GameStat (2004) | GameStat and archived int64.org protocol documentation (no source copied) |
| Character frequency ranks of GB 2312, KS X 1001, JIS, and Big5 (`packages/rehlsw_core/lib/src/common/legacy_tables.g.dart`) | LGPL-2.1-or-later (`LICENSES/LGPL-2.1.txt`, `LICENSES/LGPL-3.0.txt`) | chardet contributors, Mozilla universal charset detector | chardet 5.1.0 (https://github.com/chardet/chardet) |

## Fonts (`app/fonts`, bundled in `data/flutter_assets/fonts`)
| Part | License | Copyright | Source |
|---|---|---|---|
| Px Tahoma 10, 11, 13 and bold (`px-tahoma-10.ttf`, `px-tahoma-10-bold.ttf`, `px-tahoma-11.ttf`, `px-tahoma-11-bold.ttf`, `px-tahoma-13.ttf`, `px-tahoma-13-bold.ttf`): pixel rasters of Wine Tahoma (`wine-10.0`) with DejaVu Sans 2.37 fallback for Greek, Serbian Cyrillic, and missing Latin Extended-A glyphs | LGPL-2.1-or-later, Bitstream Vera License, Arev License, and Public Domain (`LICENSES/LGPL-2.1.txt`, `LICENSES/LGPL-3.0.txt`, `LICENSES/Bitstream-Vera.txt`) | Copyright (c) 2004 Larry Snyder (Wine Tahoma), Copyright (c) 2003 Bitstream, Inc. (Bitstream Vera Sans), Copyright (c) 2006 Tavmjong Bah (Arev glyphs in DejaVu Sans), DejaVu changes in public domain | https://www.winehq.org and https://dejavu-fonts.github.io |
| Roboto Regular and Bold (`roboto-regular.ttf`, `roboto-bold.ttf`): bundled by `app/pubspec.yaml` with the desktop and web versions so it does not fetch fonts from Google | Apache-2.0 (`LICENSES/Apache-2.0.txt`) | Copyright 2011 Google Inc. | https://github.com/googlefonts/roboto (files of the Flutter SDK, `bin/cache/artifacts/material_fonts`) |
| IBM Plex Mono (`IBMPlexMono-*.woff2`) and Libre Franklin (`LibreFranklin-*.woff2`) in `site/assets/fonts/` (website only, not bundled in desktop releases) | SIL Open Font License 1.1 (`site/assets/fonts/OFL.txt`) | IBM Corp. (IBM Plex Mono), Impallari Type (Libre Franklin) | https://github.com/IBM/plex and https://github.com/impallari/Libre-Franklin |

## Pictures and icons
| Part | License | Source |
|---|---|---|
| Open-source game icons: OpenRA, OpenRA Combined Arms, OpenHV (GPL-3.0, `LICENSES/GPL-3.0.txt`), OpenTTD (GPL-2.0, `LICENSES/GPL-2.0.txt`), OpenRCT2 (GPL-3.0, `LICENSES/GPL-3.0.txt`), Space Station 14 (MIT, `LICENSES/MIT.txt`), Luanti (LGPL-2.1-or-later / CC-BY-SA-3.0, `LICENSES/LGPL-2.1.txt`), Sauerbraten (zlib), OpenArena, Smokin' Guns, Q3Rally (GPL-2.0, `LICENSES/GPL-2.0.txt`), Unvanquished (Daemon engine, BSD-3-Clause), Teeworlds (zlib), AssaultCube, Red Eclipse (`assets/icons/games/`, shipped in `data/shipped/icons/games/`) | Respective project licenses as recorded in `docs/reference/DATA-ORIGINS.md` | Official releases and repositories |
| Other third-party game and mod icons (`assets/icons/games/`, shipped in `data/shipped/icons/games/`) | Not covered by AGPL-3.0, property of respective owners (see below) | Game files and public game listings |
| Country flags (`assets/icons/flags_atlas.png`, `assets/icons/flags_atlas.json`): 3:2 flag atlas built from Country Flags | Public Domain | https://github.com/hampusborgos/country-flags |
| reHLSW app icon and logo mark | Licensed under `AGPL-3.0-or-later` (`LICENSE.txt`). Name and icon rules are in `TRADEMARKS.md`. | This repository (`app/windows/runner/resources/app_icon.ico`, `app/linux/runner/rehlsw.png`, `assets/icons/app-icon-*.png`, `assets/icons/logo.svg`, `app/web/favicon.png`, `app/web/icons/`, `app/pixel/`) |

## Data and server lists
| Part | License | Copyright / Authors | Source |
|---|---|---|---|
| Bundled GeoIP (`data/geo/geoip.rgeo.gz`): modified binary conversion of DB-IP Country Lite for offline IP-to-country lookup with no external requests | CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/) | IP Geolocation by DB-IP | [https://db-ip.com](https://db-ip.com) |
| WARDOGS Server List: Steam lobby join links of WARDOGS servers, read at run time, not bundled | CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/) | `@inch` | https://wardogserverlist.com |

## Third-party material not covered by AGPL-3.0
Except for the open-source icons with their own licenses listed above, the 16x16 game and mod icons in `assets/icons/games/` (shipped in `data/shipped/icons/games/`) are the property of their respective trademark and copyright holders (publishers, studios, and mod authors). They are used solely to identify supported games and servers in the server browser, are not covered by the GNU AGPL-3.0-or-later license grant, and reHLSW grants no rights to them.

If you are a rights holder and want an icon removed, email `rehlsw@proton.me` or open an issue at https://github.com/triple030/reHLSW/issues naming the game or icon file path, and the icon will be removed from the repository and the next release.

## Non-affiliation and trademarks
reHLSW is an independent open-source project and is not affiliated with, endorsed by, or sponsored by Valve Corporation, Microsoft Corporation, id Software / ZeniMax Media, Epic Games, Electronic Arts, Activision, Ubisoft, or any other game publisher or developer. All game titles, logos, icons, and trademarks belong to their respective owners.

## License texts
- Full texts of GNU GPL-2.0, GNU GPL-3.0, GNU LGPL-2.1, GNU LGPL-3.0, the Bitstream Vera Fonts License, the Apache License 2.0, and the MIT License ship in `LICENSES/` (`LICENSES/GPL-2.0.txt`, `LICENSES/GPL-3.0.txt`, `LICENSES/LGPL-2.1.txt`, `LICENSES/LGPL-3.0.txt`, `LICENSES/Bitstream-Vera.txt`, `LICENSES/Apache-2.0.txt`, `LICENSES/MIT.txt`) alongside `LICENSE.txt` (GNU AGPL-3.0), `TRADEMARKS.md`, and `data/flutter_assets/NOTICES.Z`.
