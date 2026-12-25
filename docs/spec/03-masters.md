# masters

## Purpose

Get the addresses (some masters: rows) of every server of a game from the masters that list them, bounded and polite, and hand them to the queries (02-queries).
The source text of a game (01-game-catalog `masters:`) names the kind of master; the client can build every list alone, the backend can build them for all clients (I9).

## Behaviour

### sources

1. The source text `KIND:ARGS` picks the reader; several sources joined with `;` are asked together and merged by host:port, the first row wins; a note is shown only when the merged list is empty; a `gsm:` part takes the rest of the text (its pairs are joined with `;`), so it comes last (`avp2m:HOST;gsm:avp2:KEY;avp2ph:KEY`). The GameSpy names of a game are those of its gs1, gsm and pws parts (LAN names, 01 rule 41). (no case: needs several live masters; the split: hand `old-masters`)
2. Kinds: won2, dpmaster, dp, qwm, q2m, d3m, odamexm, zanm, cubem, ottd, valve, steam, gs1, gsm, 333, ut2k4, mta, mta05, nwnm, plutonium, openra, xash, tpl, pws, avp2m, w3d, crymp, t2m, ddnet, gs2. An unknown kind or none: no Internet list ("LAN only"). Case: `master-kinds`; the last three: hand `old-masters` (`packages/rehlsw_core/test/old_masters_test.dart`).
3. Every reader returns rows and a short note for the user when it got nothing ("no master answered", "no servers listed" when a master answered with an empty list, "listed servers but none answered"). (no case: UI texts of 05-server-lists)
4. A reader that gets addresses asks every server with the game's query (02-queries probe); only answered servers become rows, except where stated (OpenRA, NWN, MTA 0.5, UT2004, 333networks, W3D Hub keep master rows). Case: `openra-list`, `nwn-list`.

### won

5. WON (Half-Life): UDP, default port 27010; request `e` + 4 byte token (first 0); answer `FF FF FF FF 66 0A|0D` + next token(4) + 6 byte entries (IPv4, port big endian); token 0 ends; at most 100 pages, stop past 3000 entries; 3 s per page. Case: `won-paged`.

### valve

6. Valve master protocol: UDP, `31 FF` + last address `ip:port` 00 + filter 00, starting at `0.0.0.0:0`; answer `FF FF FF FF 66 0A` + 6 byte entries; `0.0.0.0:0` or a page that does not move ends; at most 200 pages, 20000 entries, 3 s per page. Case: `valve-0x31-paged`.
7. A community master entry `host/27010+27011`: the first port for gamedir filters (GoldSrc), the second for appid filters (Source); a master with only 27010 is not asked appid filters. Case: `valve-two-ports`.
7a. Entries whose names resolve to one address and port are one master: asked once per filter, under the first name; a name switched off (rule 65) does not stand for its address. Measured 2026-11-30: `ms.cs16.net` and `master1.cs16.net` are one address. Case: hand `valve-stream` (`packages/rehlsw_core/test/valve_stream_test.dart`).
8. hlmaster-node masters answer one UDP page (about 232): when a gamedir filter got 200 or more, `https://HOST:8443/api/servers?gamedir=DIR` is read too (8 MB, 10 s, `address` fields, IPv4). Case: `hlmaster-node-real`.
9. Filters: `valve:gamedir=X` `\gamedir\X`; `valve:appid=N` `\appid\N`; `valve:mod=X` `\appid\215|218|243750\gamedir\X` (Source SDK bases); `valve:goldsrc` the folders cstrike, valve, czero, dod, tfc, dmc, ricochet, gearbox, ns, svencoop (cstrike first: most servers), then the empty filter (the community masters' whole list: the mods no folder names; measured 2026-12-02 on gs4u: 17 ag, esf, ts, vs, action, wantedsp and gearbox servers in no folder list). The Steam Web API gets the app number in front of a GoldSrc folder (cstrike 10, tfc 20, dod 30, dmc 40, gearbox 50, ricochet 60, czero 80); valve, ns, svencoop (the old mod) and the empty filter are `\appid\70` alone (every Half-Life mod; measured with a key 2026-12-02: 1540 rows against 1293 for `\appid\70\gamedir\valve`, and `\gamedir\ns` alone gives none); each API filter asked once. A `valve:gamedir=X` part of a game with its own Steam app (Sven Co-op, app 225840) asks the Web API `\appid\N\gamedir\X`. A `valve:mod=X` game with its own Steam app (`steam:`) also asks the Web API for that app alone, not the community masters (gs4u answers an app it does not know with its whole list; measured with a key 2026-12-02: Dystopia 12, Empires 13, Synergy 55, Pirates, Vikings and Knights II 35 rows there, none under the SDK base filters). Case: `steam-api-filters`, hand `valve-goldsrc-list` (`packages/rehlsw_core/test/valve_goldsrc_list_test.dart`).
9a. The filters of a source are asked at once; the master gate (rule 66) keeps each master's requests in sequence, 5 s apart, in filter order. Measured 2026-11-30 (Half-Life (Steam), 9 filters, 3 entries on 2 addresses): one filter after the other took 85 s before any server was asked. Case: hand `valve-stream`.
10. Steam list of a game: the Web API rows (own key or the backend; both ports public, as rule 72: the API also lists relayed servers at 169.254.x.x), plus the community masters' addresses that the API does not have; API fakes are not asked (kept out when "Hide fake servers"); a curated blacklist drops its rows; extra community addresses of an appid game: when more than 40, a sample of 40 is asked first (always with A2S, whatever the game's family; fix AI12 2026-12-02: Warfork (q3) asked its sample with q3, nobody answered, and all 4740 addresses of gs4u's general list were asked), 5 or more answers and none of the app: all dropped; asked with the game's strict query, then the query ports of the game for the silent ones (an answer counts only when its extra data names the listed game port); one row per game address, the answered one wins. Case: `steam-flow-api-and-community`.
10a. Own key in a program scan: the community masters are asked while the Web API lists, and each API answer's servers that share their address with at most one other row are asked at once, so answers show in seconds (Half-Life (Steam) waited 430 s for the last of 235 pages). The fake rules still judge the whole list at the end: an early answer of a row judged fake is dropped, an address asked early is not asked again; a row the rules judge on its own (slots, dummy name, mirror) is not asked early (its answer showed, then vanished at the end); the asked and answered counts take every pass (core `steam_early_test`); a farm-size address (04 F1a): its rows asked early (at most 2) count in its sample of 8 and are not asked again, the ports the sample asks are not asked again in the last pass (their answers used; a port silent to the sample is asked again when the game's own query is not A2S), and its early answers go only when the sample proves a farm; the status reads "Asking the Valve master servers and the Steam Web API". (app `backend_lists_test`)
10b. The sample asks with the A2S query whatever the game's family: the listed addresses are Steam servers. Warfork (Quake 3 family, `valve:appid=671610`): the community masters ignored the appid filter and sent 4729 Valve servers; the sample asked them with getstatus, none answered, so all 4729 were asked and the list did not end within 15 minutes; now the A2S sample finds none of the app and drops them. (test `valve_community_family_test`)
10c. Without the Web API an appid game with folders (`folders:`) also asks the community masters for app and folder (`appid N gamedir F`, the appid port): gs4u answers an app it does not know with its general list but filters a folder. That list skips the sample of rule 10 and is joined to the app list; a general app list (sample: none of the app, or under one in five) is dropped, the folder list kept. Not asked on the Web API. Measured 2026-12-02 on gs4u: Left 4 Dead 2 199, ARK 204, Project Zomboid 23, Conan Exiles 20, Killing Floor 2 13, Quake Live 13, 7 Days to Die 10, Insurgency 10, Black Mesa 9, Rising Storm 2 7 (all 0 before). Case: hand `valve-goldsrc-list`.
11. Without the Web API: the community masters only, the same sample check (none of the app: empty list with a note; under a fifth: "Only N servers listed"), query ports, AppID filter, blacklists. (no case: as rule 10)
11a. Without the Web API and without an appid filter the list streams (05 L0): each master answer goes to the queries as it arrives, while later answers still come; one list pass at a time (02 rule 9), each takes every new address that came in meanwhile; an address listed twice is asked once; rule 58 counts over all answers. An appid source asks after its whole list (the sample of rule 10 needs it). Case: hand `valve-stream`.
11b. Every other source of several master requests streams the same way (dpmaster, `dp`, QuakeWorld, Quake 2, Doom 3, Cube, GameSpy and 333networks, PowerServer, AvP2, WON): each answer goes to the queries as it arrives, one list pass at a time; the Doom masters (rows shaped after the whole list) and UT2004 (second pass on game port + 10) wait for their whole list. Measured before: first row of Quake 3 after 20 s, Call of Duty 23 s, Medal of Honor: Allied Assault 66 s (the 5 s gate of rule 66); after: 0.06 s, 2.7 s, 0.2 s. Case: hand `master_stream_test`.
11c. An empty Valve list says "No servers listed for GAME." when a master answered (its end page, or its answer from the cache or the backend), else "The Valve master server did not answer. Try again.". fix: Dystopia, Empires and Battle Grounds 2 said "did not answer" while every master sent its end page. Case: hand `valve-goldsrc-list`.

### dpmaster

12. dpmaster (Quake 3 family): UDP, default port 27950; `FF FF FF FF "getservers PROTO empty full\n"`; answers `FF FF FF FF getserversResponse` + `\` + 6 bytes (IPv4, port big endian) per server, several packets, until `\EOT` or 2.5 s quiet; at most 20000. Case: `dpmaster-two-packets`.
13. The end mark is `\EOT` followed by three zero bytes or the end of the packet; an address that starts with the bytes E O T (69.79.84.x) is a server. Case: `dpmaster-eot-address`.
 fix: the old reader ends at `\EOT` anywhere and loses the rest of the list.
13b. `\EOT` followed by three zero bytes, or `\EOF` at the packet end, ends the list; a bare `\EOT` at the packet end ends that packet only, the next packets are read (2.5 s quiet ends). The id masters (etmaster, wolfmaster) end every packet with `\EOT`, the Activision masters every packet with `\EOT` and the last with `\EOF`; ending at the first packet kept about 100 servers a list (Enemy Territory protocol 84: 99 of 480, Call of Duty 2 protocol 118: 111 of 373). (test `dpmaster_packets_test`, real answers)
14. Kind `dpmaster`: the shared list, protocols 68, 71, 43, 67, and 66 on every host (20c). Kind `dp:host/port/protocol,...`: own masters of a game (the argument may hold spaces, "Warfork 22"). Case: `dpmaster-shared-protocols`.

### qwm

15. QuakeWorld master: UDP, default 27000; `c \n 00`; answer `FF FF FF FF 64 0A` + 6 byte entries, port big endian; until 2.5 s quiet; at most 20000. Case: `qw-master`.

### q2m

16. Quake 2 master: UDP, default 27900; `query\n`; answer `FF FF FF FF "servers"` + 1 byte + 6 byte entries, port big endian; until 2.5 s quiet; at most 20000. Case: `q2-master`.

### d3m

17. Doom 3 master: UDP, default 27650; `FF FF "getServers" 00` + int32 0 + 2 zero bytes (protocol 0 = every game and version); answer `FF FF "servers" 00` + 6 byte entries, port LITTLE endian; until 2.5 s quiet; at most 20000. Case: `d3-master`.

### odamexm

18. Odamex master: UDP, default 15000; int32 777123 LE; answer the same int, count(2 LE), entries IPv4 + port LE; at most 4000; public IPv4 only, port 0 dropped; 2.5 s. Case: `odamex-master`.

### zanm

19. Zandronum master: UDP, default 15300; `FF` + int32 5660028 + int16 2; parts: int32 6, part number (each once), block 8, then blocks of count + IPv4 + count ports (LE), 0 ends a block; int32 4 ends the list; parts may be Huffman coded (02-queries zandronum); at most 64 parts, 4000 servers, 2.5 s per part; public IPv4 only. Case: `zandronum-master`.

### doom

20. Doom and Doom II have no query of their own: the servers of the Odamex and Zandronum masters are asked with that family and shown under the asking game; Doom keeps maps `ExMy`, Doom II the rest. Case: `doom-lists`.
20c. Audit of every protocol based list against the live masters (each known protocol number asked, `getservers N empty full`); the old catalog asked one or two numbers a game and gave four games no list at all. Added, with the servers the masters listed that day: Call of Duty protocols 6, 5, 4, 2 (69 of 1.5); Call of Duty: United Offensive 22, 21 (190, had no list); Call of Duty 2 120, 119 (161); Call of Duty 4 1, 5, 8, 4 (36); Jedi Academy 25 (6); Return to Castle Wolfenstein 57, 59, 50, 58, 61 and master.iortcw.org (94); Enemy Territory 82, 83 (17); Tremulous 70, 71 on port 30700 (17); World of Padman 71 (3); Nexuiz on dpmaster.deathmask.net (16, had no list); Elite Force on master.stvef.org, efmaster.tjps.eu, master.stef1.daggolin.de protocol 24 (26, had no list; identified also by `com_gamename` EliteForce and the Lilium Voyager and cMod versions); Soldier of Fortune 2 on master.1fxmod.org 2004, 2002, 2001 (92, had no list); Quake 3 protocols 67 and 66. A scan through the program's own list path that day: Call of Duty 138 listed, 100 answered; United Offensive 126, 109; Call of Duty 2 358, 326; Jedi Academy 267, 160; Jedi Knight 2 67, 51; Return to Castle Wolfenstein 133, 59; Enemy Territory 442, 388; Tremulous 28, 28; World of Padman 8, 8; Nexuiz 16, 13; Elite Force 31, 18; Soldier of Fortune 2 92, 35. Repeat with `packages/rehlsw_core/tool/list_scan.dart`.
20e. More masters that answered that day: OpenArena (dpmaster.deathmask.net protocol 71, 107 listed, 67 OpenArena servers; they showed under Quake 3 before), Unvanquished (master.unvanquished.net 86, 13), Smokin' Guns (master.smokin-guns.org 68, 7), Alien Arena (master2.alienarena.org, Quake 2 style list, 14), Q3Rally (dpmaster.deathmask.net `Q3Rally 71`, 4; they showed under Quake 3 through its rule `Q3.*`), NetQuake (DarkPlaces servers, dpmaster.deathmask.net `DarkPlaces-Quake 3`, 25 listed, 9 answer), Quake 4 (master.quakehub.net, 19, all Quake 4; q4master.idsoftware.com lists none, no master answered for Prey, Enemy Territory: Quake Wars or Wolfenstein 2009), QuakeWorld master.quakeworld.nu (306), Enemy Territory master0.etmaster.net 84 and 82, the community master master.cod.pm for Call of Duty, United Offensive, Call of Duty 2 and 4 (each protocol of the Activision master; 4, 9, 11 and 19 servers the Activision masters lack), Jedi Academy master.jk2mv.org 26 and 25 (7 servers master.jkhub.org lacks). New identify rules: Call of Duty 1.1 to 1.5 servers that send gamename `main` (22 of 123 answers), Call of Duty 4 getinfo answers (key `ki`, protocol 1 to 8). United Offensive 1.41 and 1.51 servers that send gamename `Call of Duty` (protocols 21, 22; 4 of 167 went to Call of Duty, whose lists do not hold them; priority 501 over Call of Duty). (test `catalog_new_masters_test`, `list_filter_protocol_test`)
20f. Alien Arena shares Quake 2's query and LAN port 27910: it keeps answers of folder `arena` only (13 of 13 live servers); without it a Quake 2 LAN server on 27910 was guessed as Alien Arena (catalog order). (test `catalog_new_masters_test`, core `lan_owner_matrix_test`)
13c. An IPv6 entry (`/`, 16 bytes, port: the getserversExt form) is skipped whole: read byte by byte, a backslash among its bytes gave a made up IPv4 server and cut the next entry. (test `dpmaster_hostile_test`)
13a. A dpmaster entry of 12 hex digits is the address as text (8 digits IPv4, 4 digits port): the first Quake 3 master format, spoken by the Elite Force masters. (test `dpmaster_hex_test`)
20b. Jedi Knight 2 asks master.jk2mv.org and master.jkhub.org for protocol 16 (1.04) and 15 (1.02, 1.03): the old list held protocol 16 only (29 servers) and missed the 23 servers of protocol 15. masterjk2.ravensoft.com gave no answer and is not asked. The catalog case `catalog-effective` holds the new source.
20a. Odamex and Zandronum are the ways Doom servers are asked, not games of their own: no game list offers them (Internet, Lan, Lists and History game lists, the filter's Game box, Settings Master Servers and Supported Games, the presets of Add a game, Available Games). A row their query answers (LAN search, a single refresh, a server added by address, a saved entry) shows under Doom when its map is `ExMy` or not known yet, else under Doom II. (test `doom_fold_test`)
20d. The IWAD a Doom server names decides: doom, doom1, doomu, freedoom1 Doom; doom2, doom2f, plutonia, tnt, freedoom2, freedm Doom II; the map rule of 20 when none is told. A server on another IWAD (Heretic, Hexen, Chex Quest, Strife, Mega Man 8-bit Deathmatch `megagame.wad`) is a real server and stays (I2) under the game of the map rule, its mod folder the IWAD without its file type, so it shows as a mod entry with its name (05 L14c, L28a; names in the GZD mods table). Zandronum and Odamex records keep the IWAD as the fact `iwad`. (test core `doom_iwad_test`, fixture `test/fixtures/assign/doom-2026-12-02.jsonl`)

### cubem

21. Sauerbraten master: TCP, default 28787; `list\n`; lines `addserver IP PORT`; public IPv4, port 1 to 65534; the listed address is the info port (port + 1); 256 KB, 5000 lines, 4000 servers, 8 s. Case: `cube-master`, `cube-master-bounds`.

### ottd

22. OpenTTD Game Coordinator: TCP, default 3976; CLIENT_LISTING type 4: protocol 6, game info version 4, name "reHLSW", cursor 0; answers type 5 (count, then per server a connection string and its game info 1 to 4; count 0 ends), type 15 skipped; 4 MB, 3000 packets, 3000 servers, 15 s. Case: `openttd-coordinator`.
23. `IP:PORT` (public IPv4) is a direct server, asked by TCP; `+CODE` (1 to 32 letters or digits) is an invite only server: a row from the coordinator data without address (joinable by code), never queried. Case: `openttd-coordinator`.
23a. An invite only row is keyed by its invite code wherever rows are joined (the list, the window): keyed by address (`:0`) all of them fell into one row; the coordinator listed 7 direct and 294 invite only servers and the list showed 7. (test `openttd_invites_test`, app `openttd_invites_test`)

### gamespy

24. GameSpy 1 master: TCP, default 28900; the master greets with `\secure\CHALLENGE`; the client sends `\gamename\G\gamever\0\location\0\validate\V\final\\list\\gamename\G\final\`; the answer is `\ip\A.B.C.D:PORT` entries up to `\final\`; 4 MB, 20 s. Case: `gamespy-master`.
24a. The challenge is the text after `\secure\` up to the next backslash, 1 to 64 printable characters (PowerServer sends punctuation, measured 2026-12-01: `],?103`); a challenge of word characters only lost those masters. (no case: hand `old-masters`)
25. V is the gsmsalg answer (enctype 0) of the challenge with the game's key. Case: `gamespy-validate`.
26. Kind `gs1:name:key` or `gsm:name:key;name:key` (several names of one game); every pair on every GameSpy master of the shared list (a user game: its own list); Unreal Engine 2 names (ut2, ut2d, unreal2, unreal2d, unreal2demo) list the game port: + 10 is the query port. The 333networks JSON of the same names is added (query port, else hostport + 1). (no case: needs several masters; parts are cases)
26a. A master that answers a name with another game's list is skipped for that name: `master-lists: gamespy-skip` entries `HOST/NAME` (case blind); it is not asked, its servers are not queried. Measured 2026-12-01: ms4u.gs4u.net answers `unreal` with the same 454 servers as `ut`. (no case: hand `old-masters`)
27. 333networks JSON (`https://master.333networks.com/json/NAME`, pages `?p=N` of 50, at most 80 pages, 6 at a time, 4 MB each, 20000 rows): rows with ip, hostport, queryport, hostname, numplayers, maxplayers, mapname, gametype; kind `333:NAME` shows them as rows with a `\info\` ping (64 at a time, 1.2 s). Case: `333-list-real`.

### powerserver

Operation Flashpoint: Resistance and Arma: Cold War Assault after GameSpy (community masters of the PowerServer software, list `powerserver` in `_masters.yml`). Every rule here: hand `old-masters`.
27a. Kind `pws:NAME:KEY`, TCP, default 28900, every master of the list. Hello as rule 24 (`\basic\\secure\X`, rule 24a); the client sends `\gamename\NAME\gamever\1.99\location\0\validate\V\enctype\3\final\\queryid\1.1\\list\cmp\gamename\NAME\final\`; V is the gsmsalg of rule 25 with each result byte XORed with the key byte (`i % key length`) before the encoding (enctype 2 and 3).
27b. The answer (enctype 3): `FF FF FF FF`, int32 big endian bytes of IPv4 entries, int32 big endian bytes of IPv6 entries, then 6 byte IPv4 entries (port big endian) and 18 byte IPv6 entries; IPv6 entries are skipped; a count that is no multiple of 6 or 18, or longer than the answer, refuses the whole answer; 64 KB, 10000 entries, 10 s. The listed port is the query port (game port + 1).

### avp2m

Alien vs. Predator 2 after GameSpy (the community Master Server Patch, read from its client shell code, static only). Every rule here: hand `old-masters`.
27c. Kind `avp2m:HOST[/PORT]`, TCP, default 28900. The client sends `002` 01 and 16 random bytes; the master sends a banner up to and including byte 02 (at most 256 bytes, without 02: refused), then int32 little endian length and the body (64 KB at most; a shorter body than its length: refused); 10 s.
27d. Decoding: B is the body; on B[8 .. len - 9) XOR in turn with the fixed 16 byte key (int32 LE 0xCB3C6, 0x388B9, 0x1B66D89, 0x9E2B7F), random bytes 0 to 7, B[0..8), random bytes 8 to 15, the last 8 bytes of B; each key repeats (`i % key length`). The text from B[8] is `COUNT` 01, then `A.B.C.D:PORT` lines up to 02 or the end; at most 5000 lines; public IPv4 only (rule 56). The listed port is the query port and the game port.

### w3d

C&C Renegade (and the W3D Hub games) through the W3D Hub server list. Every rule here: hand `old-masters`.
27e. Kind `w3d:GAME` (GAME `^[a-z0-9]{1,16}$`, `ren` for Renegade); one HTTPS JSON list (default `https://gsh.w3dhub.com/listings/getAll/v2?statusLevel=2`, master list `w3dhub`), 2 MB, JSON depth 8, 2000 entries, 15 s. Entries with `game` = GAME give address (public IPv4) and port (1 to 65535); status gives name (120), map (64, a `.mix` end dropped), maxplayers, players (numplayers, else the length of players, 0 to 1000), password (true).
27f. The rows are shown as the list gives them, unqueried (most servers answer no query on a known port; measured 2026-12-01: 1 of 5 on GameSpy port 25300).

27g. Kind `crymp` (Crysis): the CryMP list (default `https://crymp.org/api/servers`, master list `crymp`), 2 MB, JSON depth 8, 2000 entries, 15 s; entries give ip (public IPv4), port, name (120), mapnm (else map, 64), numpl, maxpl (0 to 1000), pass ("1"), ver; shown unqueried as 27f. Measured that day: 14 servers; Crysis had no list. (test `own_https_lists_test`, real answer)

27h. Kind `gs2:GAME:KEY` (GameSpy server browsing 2, Halo after GameSpy): TCP to every master of the list `gamespy2` (default port 28910; `hosthpc.com/28910`, the master the Halo 1.0.10 patch uses); request: length (2 bytes), 1, 3, game version 0 (4 bytes), GAME, GAME, 8 random printable validate characters, empty filter, empty field list, no options. The answer is enctypeX encrypted with KEY and the validate characters (header: byte 0 XOR EC + 2, then XOR EA bytes of key data); decrypted: your address, the usual port (FF FF = error), the field and value tables, then per server a flag byte, IPv4, the port when flag 10, local address (flag 02), ICMP address (flag 08), local port (flag 20), the field values (flag 40); flag 0 and FF FF FF FF end it. Public IPv4, 20000 servers, 2 MB, 15 s; the servers are asked with the game's query. Measured that day: Halo PC (`halor`) 81 listed, 73 answered; Halo Custom Edition (`halom`) 205 listed, 162 answered; key e4Rd9J. The decoder is a port of Luigi Auriemma's enctypeX decoder (GPL 2 or later). (test `gamespy2_test`, real answers)
 fix: the answer is decrypted as it comes, each byte once; decrypting all of it again per chunk kept the UI thread busy 15 s for a 2 MB answer dripped in 1460 byte chunks. (test `gamespy2_hostile_test`)

### ut2k4

28. UT2004 master: TCP, default 28902; packets are int32 length + body. Master: challenge; client: compact strings "", "", "UT2K4CLIENT", int32 version 3369, byte 3, "int", 13 zero bytes; master "APPROVED"; client `00`; master "VERIFIED"; client `00 00` (request 0, no filter); master: count, then one packet per server: IPv4, game port(2), query port(2), name, map, group (compact strings), players, max, int32 flags (bit 1 password), optional bots; at most 20000, packet 1 MB, 25 s. Case: `ut2004-master`.
29. Killing Floor and Red Orchestra share the master: `ut2k4:GROUP` keeps rows whose group holds GROUP (KFGameType also groups starting KF); plain `ut2k4` drops KFGameType, ROTeamGame and KF groups. Case: `ut2004-groups`.
30. The rows are kept (master data) and refreshed by the native UDP query: info 1.5 s, rules 0.9 s, 128 at a time. (no case: covered by 02-queries ut2004)
30a. Listed rows carry the master's game port and query port, so an answer on either port lands on the same row. A server silent on the query port is asked once more after the pass, with the game's probe on game port + 10 (GameSpy, servers with the native query off); its row keeps the game port and takes + 10 as query port; a server that answered is not asked again. Measured 2026-12-01: 533 of 668 answered the native query, 24 of the 135 silent answered on + 10. (no case: hand `old-masters`)

### openra

31. OpenRA: one HTTPS JSON list (default `https://master.openra.net/games?type=json`, master list `openra`); kind `openra:MOD`; rows of the mod (part of `mods` before `@`, version after it), map cut to 8, state 1 Waiting, 2 Playing, 3 Over, protected = password; 2 MB, 5000 entries, 15 s; public IPv4 only (rows are shown unqueried). Case: `openra-list`. Case: `openra-list-real` (real body).

### nwnm

32. NWN Enhanced Edition: `nwnm:https://...`; HTTPS only, no redirects, 4 MB, 5000 entries, JSON depth 8; host, port, session_name, module_name, current_players, max_players, passworded, build, game_type; public IPv4 only; servers that do not answer the NWN query stay with the master data. Case: `nwn-list`. Case: `nwn-list-real` (real body).

### mta

33. MTA:SA: `mta:HOST/PATH` over HTTPS (15 s, 4 MB): header format 2, records with a length (from the record start), IPv4 bytes reversed, game port, players, max (big endian), name and version (length byte), password flag; a broken record ends the list; at most 20000; servers asked with ASE on game port + 123. Case: `mta-list`. Case: `mta-list-real` (real body).

### mta05

34. MTA 0.5: `mta05:HOST[@sha256=FP]`, HTTPS GET `/` (12 s, 400 KB): an HTML table, rows name, ip:port, map, `players / max`; entities decoded; regex with fixed bounds and a 2 s limit; 2000 rows; rows kept when the server does not answer ASE. Case: `mta05-html-list`.
35. A certificate that fails the normal check is accepted only when its SHA-256 is in the user's `trusted-certs.txt` for exactly that host (or pinned in the source); the error names the line to add. Nothing is trusted by default. (no case: TLS) The file lies in the data folder, read at each use (100 KB, lines `host sha256 # note`, colons and case ignored); today only MTA 0.5 masters (rule 34) use it. Test `pin_mask_test.dart`.

### xash

36. Xash3D FWGS: `xash:DIR` or `xash:*`; HTTPS text files under the base (master list `xash`, default `https://raw.githubusercontent.com/FWGS/server-list/gh-pages/v1/`): `gamedirs` index (200 lines, 32 folders, folders with 0 live servers skipped), `servers/DIR` (1 MB, 10000 lines): lines `ip ADDR` (Xash, protocol 49) and `gs ADDR` (GoldSrc that lets Xash in, 48); default port 27015; at most 64 host names resolved (3 s each). Case: `xash-list-real`, `xash-list-one-dir`.

### plutonium

37. Plutonium (CoD WaW, MW3): `plutonium:GAME`, one HTTPS JSON list (default `https://plutonium.pw/api/servers`, 8 MB, depth 16, 20000 entries): entries with `game` = GAME give ip and port; servers asked with the game's query. Case: `plutonium-list-real`.

37a. Kind `t2m:HOST` (Tribes 2): HTTPS GET `https://HOST/list` (64 KB, 15 s), one `ip:port` a line, public IPv4, 2000 lines at most; the servers asked with the game's query. Measured that day: master.tribesnext.com listed 24, 23 answered; Tribes 2 had no list. (test `own_https_lists_test`, real answer)

37b. Kind `ddnet` (Teeworlds and DDNet): the DDNet list (default `https://master1.ddnet.org/ddnet/15/servers.json`, master list `ddnet`), 8 MB, JSON depth 10, 6000 servers, 15 s; per server the first `tw-0.6+udp://` address (public IPv4), else the first `tw-0.7+udp://` one; name, map, clients, max clients, password, game type, version from the list. The 0.6 addresses are asked with the Teeworlds query (02 rule 61c); 0.7 only servers and the silent ones are shown as the list gives them (it holds servers that registered within the last minute). Measured that day: 1395 servers (1402 0.6 and 786 0.7 addresses). AssaultCube (ms.cubers.net:28760, 53 servers) and Red Eclipse (play.redeclipse.net:28800, 13) answer the Sauerbraten master request (`cubem`). (test `new_families_test`, real answers)

### template

38. A query template's master: `master-url` http(s) GET (12 s, 4 MB, no redirects), `master-path` dotted path to an array of `ip:port` texts or objects (address/addr/ip/host + port); IPv4, port + port-offset in range; at most 3000. Case: `template-master`.

### steam-api

39. Steam Web API `IGameServersService/GetServerList/v1/?key=KEY&limit=20000&filter=F`: one answer at most 10000 rows; 9900 or more counts as capped. Case: `steam-api-exclusion-round`.
40. A row: addr (query address), gameport, name (100), map (60), players, max_players, bots, appid, gamedir (40), version (40); IPv4 only; version 1.1.x of a GoldSrc game gets protocol 48, only when the app is a GoldSrc engine app (10, 20, 30, 40, 50, 60, 70, 80, 100, 130) or none. fix: every Insurgency: Sandstorm row says 1.1.0.0, the 558 rows got protocol 48 and the list rules dropped them. Case: `steam-api-row`, hand `valve-goldsrc-list`.
41. A capped answer: farm IPs found so far are excluded (`\nor\N\gameaddr\IP...`, biggest first, at most 240) and the filter asked again (at most 16 rounds; a round without a new farm and without new rows stops); still capped: split by the first one and two letters of the name (a to z, 0 to 9, and `\nor\` of them for the rest), then by yes/no filters (empty, noplayers, secure, dedicated, linux, full, proxy, whitelisted); still capped: not complete. Case: `steam-api-exclusion-round`.
 fix: farm IPs with the same count keep the order first seen (the old order of ties is hash order, random per run).
42. Farm IP (for the fetch only, no verdict): 64 or more rows, or 10 or more where half the names repeat or half are generated tokens (12 to 32 letters and digits, the kind switching at least every third character). Case: `steam-api-farm-ips`, `steam-api-random-token`.
43. The farm IPs of a complete fetch are kept 7 days per filter and excluded from the first request of the next fetch. (no case: state over days)
44. An empty answer is asked against the control filter `\appid\730` (limit 1, its row only counted): control answers = really empty; control empty = Steam throttles: pause 30 s x try and ask again. Case: `steam-api-empty-control`.
45. Emergency brake: 8 throttled answers in a row, or the fourth for one part: no API call for 30 minutes for every list; the fetch ends not complete (never "empty"). Case: `steam-api-brake`, `steam-api-brake-holds`.
46. Pace: at most 3 requests at a time, starts 300 ms apart; HTTP 429 or 503: nothing until Retry-After (5 to 120 s, default 30); other failures 4 more tries, 1.5 s x try apart, but no answer at all (no connection, timeout) is not tried again; 403 = key refused, stop; answer at most 24 MB, JSON depth 16, 90 s (the program 30 s: its scan waits for the API before the masters; a dropped network held a Valve scan 465 s); a daily call budget (backend). Case: `steam-api-429-retry-after`, `steam-api-429-min-pause`, `steam-api-403`, `steam-api-retry-500`, `steam-api-daily-budget`.
47. A fetch tells whether it was complete; an incomplete list never replaces a complete one on the backend. (no case: backend, 05-server-lists)
48. The key comes from `REHLSW_STEAM_KEY`, the session, or the protected store. It is never logged. A key is 32 hex characters, and the key test is one call `limit=1 filter=\appid\730`. (no case: secret)

### backend-lists

49. With the built-in Steam server feed enabled (setting `lists.service` not 0), a scan first requests `GET <feed>/v1/servers/GAME` (GAME `^[a-z0-9_]{1,24}$`, gzip). Its lists stand in for matching master keys, while any missing source is queried directly. On HTTP 404 or any failure, all masters are queried directly. (no case: feed client)
50. Answer v1: `{"v":1,"at":T,"lists":[{"k":KEY,"at":T,"ok":B,"a":[ADDR...],"r":[ROW...],"f":N}]}`. ADDR is `a.b.c.d:p` or `[v6]:p`, port 1 to 65535, no hostnames. ROW has 11 fields [query address, game port, name, map, players, max, bots, version, folder, app, protocol] with cleaned bounded text and bounded numbers. Key length 1 to 200, at most 64 lists, 100000 entries per list, 24 MB unpacked, JSON depth 8. Anything else is refused. Case: `service-answer-parse`, `service-answer-refused`, `service-addr-forms`.
51. Client cache: an answer is reused for 5 minutes. Up to 2 hours an older answer is revalidated with its ETag (304 keeps it). After a failure the feed is skipped for 2 minutes and any cached answer is reused. Any 404 means no hosted list (query masters directly, retry after 5 minutes). Any other non-200 status (including 202) counts as a failure. Case: `backend-client-cache`.
52. Snapshot merge rules apply on list updates: a list dropping below half the previous count merges with the old list for an hour (marked not ok), an abnormal spike over 4x and 2000+ entries holds the previous list for an hour, silent masters keep their prior list (not ok), entries older than 7 days expire, only public addresses are accepted, and at most 64 lists are kept. Case: `service-merge`.
53. The feed never queries game servers directly for client lists: clients query each game server themselves. (no case: client behavior)

### cache

54. A master answer is kept per key (master, filter, protocol) 5 minutes and serves every game that asks the same key; a request already running is joined; an empty answer is not kept, except a Valve master's end page (it answered: no servers for the filter); at most 40 keys (the oldest goes); "Refresh all" forgets answers older than 60 s (rule 68); the backend's refresh asks again (Fresh). Case: `master-cache`, `master-cache-age`, hand `valve-stream`.
 fix: the old app forgot everything on Refresh all, so repeated Refresh asked every master again.
55. A request runs on its own with a 30 minute limit, so a cancelled scan does not spoil the answer for the next game. (no case: timing)

### targets

56. Addresses from a master are foreign data. A master on the Internet may name only public addresses: no 0/8, 127/8, 224/4 and up, 169.254/16, 192.0.0/24, 192.0.2/24, 198.18/15, 198.51.100/24, 203.0.113/24, no private nets (10/8, 172.16/12, 192.168/16, 100.64/10); IPv6 only global unicast (2000::/3); IPv4 mapped IPv6 is read as IPv4; port 1 to 65535. Case: `targets-public-only`.
57. A master inside the LAN (lan-masters) may name addresses of the own networks. (no case: depends on the machine's networks)
58. At most 300 ports per address, duplicates once, at most 150000 addresses per list. Case: `targets-per-ip`.
59. Rows a master names (UT2004, 333networks): game and query port (0 = game port + 1) both pass, one row per address and game port. Case: `master-rows`.

### lan-masters

60. A source counts as a LAN master when one of its host words (16 at most, with a dot) is a private IP, 100.64/10, or ends in .lan, .local, .home, .internal, .localdomain, .home.arpa, .intranet, .corp; other names by DNS (1.5 s, kept 10 minutes, a failure not kept). Case: `master-host-lan`, `master-source-hosts`.

### user-masters

61. The user may replace the built-in list of a slot (section `masters:` of games_user.yml, the Masters page): slots won2, dpmaster, gs1 (gamespy), ut2k4, valve (steam), qwm, q2m, d3m, zanm, cubem, ottd, odamexm, and `game:KEY` for a game's own list; `gamekey:KEY = name:KEY` gives a user GameSpy game its name and key. Case: `master-slots`.
61a. The scans read the slots: a source part of kind won2, dpmaster, gs1 or gsm (slot gs1), ut2k4, valve, qwm, q2m, d3m, zanm, cubem, ottd, odamexm asks the user's entries of its slot in place of the built-in list, a `dp:` part those of `game:KEY` (entries with a protocol only); an empty slot or one without a valid entry (rule 62) changes nothing. Of an entry the scan takes host and one port (dp: and the protocol). User entries pass the same readers and the master gate (rule 66); unlike a built-in master, the address of a user entry is never let through the packet budget of servers (02 rule 88): an address somebody typed stays under it. Rule 63 (a source made from the own slot of a game without one) is not read by the scans yet: such a game takes no entries (13 S19e). Before, only the valve slot was read; every other saved list was asked by nobody. (no case: core test `user_masters_scan_test`)
62. An entry: `host`, `host:port`, `host:port+port`, `host:port/arg`; host `^[A-Za-z0-9][A-Za-z0-9.-]{0,98}$`, ports 1 to 65535, arg 40 of `[A-Za-z0-9_-:.]`; kept as `host/port/arg`; at most 20, duplicates once (case blind); anything else dropped. Case: `master-entries`, `master-entries-limit`.
63. A game without a built-in source gets one from its own slot: q3 `dp:`, q2 `q2m:`, qw `qwm:`, d3 `d3m:`, goldsrc `won2`, gs1 and gs3 `gs1:` with the user's game key (none: no source); a dp entry needs host/port/protocol. Case: `master-effective`.
63a. The scans read rule 63: a game without a built-in source (none, or `steam`) whose own slot `game:KEY` has a valid entry (rule 62), or a gs1 or gs3 game with a `gamekey:KEY`, is scanned from the source rule 63 gives, and counts as a game with an Internet list everywhere (the Internet game lists, the sidebar, Find servers, Server sources). The source asks the own slot, never the shared slot of its kind: q2 `q2m:`, qw `qwm:` and d3 `d3m:` with the default port of the kind, q3 `dp:` only entries with a protocol, goldsrc the WON readers on the own entries, gs1 and gs3 the own entries or, without one, the built-in GameSpy masters with the user's name and key. Without a valid own entry and without a game key the game has no source (a goldsrc game never falls to the shared WON masters by itself). The addresses are user entries (rule 61a: under the packet budget of a server, the master gate of rule 66). Settings > Master Servers edits the own slot of such a game (13 S19e); a gs1 or gs3 game without a `gamekey:KEY` in games_user.yml says it has no master server list. Before, such a game said "This game has no master server list." and took no entries. (no case: core test `user_masters_scan_test`, app test `own_slot_scan_test`)
64. The Masters page test asks each entry once (20 s) and says count, time, or why not (TCP masters: reachable or not). (no case: UI, 13-settings)
64a. The test asks only entries that pass rule 62; its packets pass the program's gate (02 rule 88) and count in its traffic (rule 70), and the tested address is not noted as a master there. Before, the test left the gate with its own network and marked every tested address as a master, so later packets to it were outside the budget. (no case: core test `user_masters_scan_test`)

### sources-window

65. Each source of a scan (master host, "Steam") is shown with its count and where it came from (column "Provided by" as in the old app: backend, direct, both, no answer, off; Steam with a key the Web API did not take: "Key refused" for a 403, else no answer, never blank; a master that answered with no servers is 0 from it, "No answer" only for silence); the user may switch a source off per game (setting `lists.off.GAME`, at most 50 names): it is not asked. (no case: UI state, 05-server-lists)

### politeness

66. Requests to one master address go in sequence, starts 5 s apart, through the core's master gate (every UDP and TCP reader); several protocols (kind `dpmaster`: 68, 71, 43) and several games on one master queue there. Case: hand `budget` (`packages/rehlsw_core/test/budget_test.dart`).
67. Master host names: the DNS answer is kept an hour (a failure is not kept), 4 s per lookup; an answer 0.0.0.0/8, 127/8, multicast, broadcast, `::` or `::1` is never asked and the source shows "dns blocked" (Server sources), not "no answer". Private answers stay allowed (LAN masters, rule 60). Case: hand `budget`.
68. Refresh all serves master answers younger than 60 s from the cache (rule 54); a silent UDP master is not asked again at once (each reader asks once per scan). Case: hand `budget`.
69. A liveness check (the Masters page test, rule 64) uses a minimal per-protocol probe rather than a full list, one request per master in sequence. (no case: liveness check)
70. Servers a master names are asked as 02 rules 9 and 89 say: per address 6 at once, then 5 a second. Traffic: the core counts bytes and packets in and out of every query, master, HTTP list, and RCON call of its network (UDP payloads, TCP bytes, HTTP bodies, and HTTP request URLs), totals and a rate over the last seconds (`QueryEnv.traffic`). The status bar meter reads it. Case: hand `budget` (traffic).

## Limits

- UDP readers: 20000 entries, 2.5 s quiet gap (WON, Valve 3 s per page); WON 100 pages, Valve 200 pages.
- TCP readers: GameSpy 4 MB / 20 s, UT2004 20000 / 25 s, Cube 256 KB / 8 s, OpenTTD 4 MB / 15 s, PowerServer 64 KB / 10 s, AvP2 64 KB / 10 s.
- HTTPS: OpenRA 2 MB, W3D Hub 2 MB, NWN 4 MB, MTA 4 MB, MTA 0.5 400 KB, Xash 1 MB per file, Plutonium 8 MB, 333networks 4 MB per page, hlmaster-node 8 MB.
- Targets: 300 ports per address, 150000 addresses. Steam API: 10000 per answer, 240 excluded IPs, 16 rounds.
- fix: the UDP readers end only at a quiet gap; a master that keeps sending other packets keeps a reader open until the 30 minute limit; the rebuild gives every reader a total limit of 15 s. (no case: timing)

## Data

- Default master lists: `data/games/_masters.yml` (01-game-catalog master-lists); xash, plutonium, openra, w3dhub fall back to the addresses above when the list is missing; powerserver has no fallback.
- Master answers are cached by key `KIND:host[:port][:arg]` (also the backend list keys): `won:H`, `valve:H:PORT:FILTER`, `dp:H[:PORT]:PROTO`, `qw:`, `q2:`, `d3:`, `odamex:`, `zan:`, `cube:`, `ottd:`, `ottdinv:`, `gs1:H:NAME`, `pws:H:NAME`, `avp2:H:PORT`, `ut2k4:H:PORT`, `api:FILTER`.

## Edge cases

- gs4u ignores the appid filter for many games and sends its general list: the sample check keeps them out (rule 10).
- gs4u lists game ports for DayZ and Arma 3: the game's query ports find them (rule 10, 01-game-catalog query-ports).
- The masters list game ports for Rust too: of 200 listed, 5 answered on the listed port, 80 on +10, 48 on +1, 31 on +2 (the answer names the listed port as its game port); Rust has the query ports +10, +1, +2 (live: 1 of 460 answered before, 302 after).
- gs4u (ms4u.gs4u.net:28900) answers the GameSpy name `unreal` with its `ut` list: the GameSpy name list filter keeps them out (01 rule 41).
- The masters of the 333networks software keep a server some hours after its last heartbeat; OpenSpy drops it sooner. The silent rest of a GameSpy list are master leftovers, no protocol fault.
- No cheaper GoldSrc filter: an empty filter got 2212, then 788 addresses from ms.gs4u.net (the 9 folders: 2187, 1404 of them missing the second time) and one UDP page from ms.cs16.net; its HTTPS list without a folder is the cstrike list. The 9 folders stay (rule 9).
- A master listing private addresses of its own LAN is fine only when the master itself is in the LAN (rule 57).
- Steam throttles with HTTP 200 and no rows: never read as an empty list (rule 44).

## Acceptance

Golden data: `tests/golden/03-masters/`. Real master bodies (`*-real`) were fetched once (GET, bounded) and cut; names are placeholders and addresses stand-ins: documentation nets, or anycast DNS nets where the reader keeps public addresses only (nothing is ever sent to them, the harness catches the probes). Reader cases run a fake master on 127.0.0.1 that answers the listed requests with the listed files; the requests sent and the server set (in order) must match. List parser and rule cases are pure. Timing cases (`steam-api-*`, `master-cache-age`, `backend-client-cache`) move the clock of cache entries and counters back in the harness (simulated time) or measure real gaps (rounded down to 500 ms).
