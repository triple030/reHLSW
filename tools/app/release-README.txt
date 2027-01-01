           _   _ _     ____ __        __
  _ __ ___| | | | |   / ___|\ \      / /
 | '__/ _ \ |_| | |   \___ \ \ \ /\ / /
 | | |  __/  _  | |___ ___) | \ V  V /
 |_|  \___|_| |_|_____|____/   \_/\_/

 reHLSW vVERSION - The game server browser for the games that never died.

======================================================================

 Author     : triple (Berlin, Germany)
 GitHub     : https://github.com/triple030/reHLSW
 reHLSW Web : https://lite.rehlsw.workers.dev
 Discord    : https://discord.gg/JsQGqjFXR
 License    : GNU AGPL v3.0 or later (see LICENSE.txt)

======================================================================

 1. GETTING STARTED (Windows x64)
 --------------------------------
 Double-click rehlsw.exe to start (Windows 10 or Windows 11, 64-bit).
 Original game files are not included.

 Portable ZIP:
   All your settings, favorites, history, and custom themes live in
   data\user\ right next to rehlsw.exe (or %APPDATA%\reHLSW if the
   folder is read-only).
   To update later: close reHLSW, copy your data\user\ folder aside
   (plus data\usergames\ if you made custom games), unzip the new
   version into a clean folder, and copy data\user\ (and
   data\usergames\ if used) back in.

 Installer (rehlsw-VERSION-setup.exe):
   Your settings live in %APPDATA%\reHLSW and stay safe across updates.

 Custom folder:
   Set the REHLSW_DATA environment variable to an absolute path if you
   want to store your data somewhere else.

 2. WHAT YOU CAN DO
 ------------------
 - Browse servers & LAN:
   Pick any of the 172 supported games in the sidebar to browse
   internet servers or scan your local LAN and VPN. Use Favorites,
   custom lists, History, and Filters to find active servers fast.
   Fake servers and clone spam are filtered out automatically across
   Steam and classic game lists (including Counter-Strike 1.6,
   Counter-Strike: Source, Counter-Strike 2, Half-Life, DayZ, and
   Quake 3) using local checks and the shared fake-server blocklist.

 - Live server preview & auto-retry:
   Click a server to see live players, map, cvars, and ping graph at
   the bottom, or double-click for a separate Server Info window.
   Turn on auto-retry to join automatically as soon as a slot opens.

 - Games & open clients:
   Open Games to scan your installed games and keep multiple versions
   side by side (like HL 1.0.1.6, HL 1.1.1.0, CS 1.5, CS 1.6, and CS
   Betas). You can also install supported free open-source game
   clients directly from the Games window.

 - RCON:
   Click Rcon on any supported server (14 engines) for Console,
   Chat, Players, Maps, Bans, live Log, inline CVAR editor, and
   Stats.

 - Skins, themes & languages:
   Open Settings -> Interface to switch live between 3 skins (reHLSW,
   reHLSW Retro, 2003), 20 built-in color themes, 3 UI sizes, and 29
   languages. Click "Customize theme..." to tweak colors, borders,
   and transparency live and save .yml themes, or click "Import..."
   to load classic Half-Life TrackerScheme.res files.
   Tip: Ctrl+Plus, Ctrl+Minus, and Ctrl+0 zoom the UI live.

 3. STEAM SERVER LISTS
 ---------------------
 Steam server lists work right away in official releases. You do not
 need a Steam API key, because official builds use the built-in
 read-only server feed at master.rehlsw.workers.dev (and 120+
 non-Steam games and LAN scans never need a key either). For direct
 queries to Valve's Steam Web API, add your own free Steam Web API
 key in Settings -> Master Servers -> Steam. Self-builds can use a
 Steam Web API key or a custom HTTPS feed URL there. See PRIVACY.md
 for full key storage and network details.

 4. CHANGELOG
 ------------
 v1.1.0 (2026-12-28)
 - Local map previews from installed files for 25 games, L4D2 mode
   and Official Valve filters, Russia / East region, optional EU
   sub-regions, country filtering, and persistent global filters.
 - Optional auto-refresh for visible servers, viewport refresh on
   scroll, refresh on select, right-click Refresh, DayZ Workshop mod
   detection, rolling GitHub client installs, .7z extraction, and
   --debug-log mode.
 - Hide fake servers enabled by default with expanded detection,
   better preview details, and latency tie-breaking on Players sort.
 - Fixed Windows exit hangs, Steam CS 1.6 joining while running,
   GeoIP datacenter blocks, Linux tray detection, and game/protocol
   queries across UT, CoD 4, Doom, Half-Life, Valheim, and more.

 v1.0.0 (2026-12-24)
 - First public release for Windows (x64) and Linux (x64 and arm64).
 - Live server browser for 172 games, LAN/VPN scanner, fake-server
   filtering, favorites, history, ping graph, and auto-retry.
 - Multi-version game launcher and open-source game client
   downloader.
 - RCON console across 14 engines (Console, Chat, Players, Maps,
   Bans, Log, inline CVAR editor, Stats).
 - 3 skins (reHLSW, reHLSW Retro, 2003), 20 color themes, live Theme
   Editor (.yml export and Half-Life .res import), and 29 languages.

 5. CREDITS & SPECIAL THANKS
 ---------------------------
 Special Thanks:
   Timo Stripf - Thanks for creating the original HLSW, which helped
   thousands of players, clans, and server admins manage matches and
   browse servers back in the day. reHLSW would not exist without his
   work. Thank you!

 Master Lists & Services:
   Valve / Steam Web API, won2.steamlessproject.nl, 333networks.com,
   GoneSpy, QTracker, gs4u.net, oldunreal.com, The Errorist network,
   master.hypercoop.tk, frag-net.com, noccer.de, bflist.io, playbf2.ru,
   swat4stats.com, cs16.net, order-of-phalanx.net, FWGS, W3D Hub,
   TribesNext, ofpisnotdead.com, hosthpc.com, avp2msp.com, CryMP,
   ioquake3, dpmaster (deathmask.net), q2servers.com, quakeservers.net,
   quakeworld.nu, quakeone.com, JK2MV, JKHub, ET: Legacy, iortcw.org,
   cod.pm, cod4x.ovh, Plutonium, IW4x, AlterWare, open.mp, MTA:SA,
   DDNet, Odamex, Zandronum, Beamdog, OpenRA, OpenTTD, Soldat,
   Space Station 14, Luanti, OpenRCT2, Wardog Servers (wardogservers.com),
   WARDOGS Server List (wardogserverlist.com, CC BY 4.0), baseq.fr,
   cubers.net, sauerbraten.org, redeclipse.net, retro-core.de,
   excessiveplus.net, fodquake.net, etmaster.net, 1fxmod.org,
   stvef.org, tjps.eu, daggolin.de, quakehub.net, forbidden.gg,
   alienarena.org, smokin-guns.org, tremulous.net, unvanquished.net,
   urbanterror.info, worldofpadman.com.

 Data & Assets:
   Offline country lookup uses a modified binary conversion of IP
   Geolocation by DB-IP (db-ip.com, DB-IP Country Lite, CC BY 4.0)
   and Country Flags (github.com/hampusborgos/country-flags, Public
   Domain).

 Thanks:
   Everyone who keeps old servers and games alive, ReHLDS team,
   Steamlessproject for 20+ years of running WON2, 333networks,
   GoneSpy, bflist.io, The Errorist network, the OpenSpy team,
   dpmaster and all community master servers, Juri Hahn for the gs4u
   master server and GS4u.net, M. Duivenvoorde for master.hypercoop.tk,
   Smirftsch for oldunreal.com, order-of-phalanx.net, ben from NDLP
   (cstrike.ndlp.info), a1batross (FWGS) for Xash3D FWGS and their
   server list, the whole WON2 community, Cnegurozka for
   betastrike.net, CS Beta 6.1 Discord, Ch0wW from BaseQ.fr, Eisbaer
   (eisbaer.essentrix.net), BAILOPAN for AMXX and CSDM, YaPB team,
   DAXS - Dachschaden, @xcausxn for Wardog Servers, @inch for
   WARDOGS Server List, schuh, w0000tz, huetchentraeger,
   ScreaMisKing, nonni, Chrizhype, Holly, Bzdelnick, croniXs, $ilver$oldier, Marcus (hl.la10cy.net), hypE,
   Froop, the old Warsow community, and DM17*ELITE'Z*.

 Privacy, Security & Licenses:
   Network disclosure and privacy details: PRIVACY.md
   Vulnerability reporting and release verification: SECURITY.md
   Full license text and third-party notices: LICENSE.txt,
   LICENSES/THIRD-PARTY-NOTICES.md, and in-app under
   Settings -> Interface -> Credits...
