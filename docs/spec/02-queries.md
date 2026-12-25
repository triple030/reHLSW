# queries

## Purpose

Ask a game server in its own protocol and turn the answer into one server record: name, map, players, max, password, folder, protocol, version, mode, ping; in detail also the players, the rules (server variables), OS and type.
Old protocols count as much as new ones (I8). Every parser of foreign data is bounded (I7). No server is asked often or fast enough to ban us (I6).

## Behaviour

### record

1. A server record: name, game (display name of the asking game), players, max, map, ping ms, host, port (game port), password, folder, protocol, mode, query port, bots, version text, description, AppID, raw facts (the values the rules of 01-game-catalog see), invite (OpenTTD), game key (GameSpy game name), no-extra flag. Case: every parse case.
2. A detail result: the record, the player list (name, score, third column), the rules in answer order, OS, server type, protocol. Case: every `live-*` case.
3. The family of a game decides the request, the parser, the query port and the detail; a game whose family is unknown gets no answer. Case: `native-requests`, `q3-probes`, `gs1-probes`, `live-zandronum-none`.
4. Families: goldsrc, q3, qw, q2, d3, gs1, gs3, ase, tribes, tribes2, moh, nwn, odamex, savage, cube, openttd, mc, mcpe, ts3, zandronum, tpl. Query port from the game port: gs1 +1, cube +1, ase +123, tpl + its port-offset, others the game port. Case: `gs1-probes`, `native-requests`, `live-ase`, `live-cube-extinfo`.

### probe

5. Probe of one server (list rows): send every request of the family, wait 1.5 s; no answer: send them once more, wait 1.5 s; still none: no row. Case: `probe-retry-once`, `probe-silent`.
5b. fix: an answer the list does not keep for the asked game ends nothing: the probe reads on (4 packets at most) and the next answer may be the row. A crossplay HLDS answers `details` as WON (protocol 46 or 40) and A2S_INFO as Steam (48); as a Half-Life (Steam) entry the WON answer came first, so the row said no answer until a click asked again. (test `probe_keeps_test` in core)
 note (build): real captures replay with the oracle ports: 48000 + 20 per set, a query port argument + 5, Medal of Honor on its game port.
5a. Quake 3 family: a server silent to getstatus both times is asked getinfo once (1.5 s); its info answer is the row (no player list). Call of Duty 4 X servers answer getinfo only and never got a row. The bulk pass of rule 9 does the same in a third round. (test `q3_getinfo_fallback_test`)
6. Up to 4 packets are read; a challenge answer is answered and the wait starts again; the first packet the parser accepts is the answer. Case: `probe-a2s-challenge`.
7. Ping = time from the last send (or the challenge reply) to the answer. (no case: timing; cases leave ping out)
8. The accepted answer gets the query port it came from; the family may finish it (GoldSrc version table, GameSpy 1 password query); then the list filter of 01-game-catalog decides. Case: `probe-a2s-challenge`, `probe-wrong-appid`, `probe-gs1-password-fixed`.
9. Big lists (64 or more addresses, UDP family with requests): one socket for all; per address the first 6 at once, then 5 a second (one per 200 ms); 100 servers per 100 ms; a second round for the silent ones; 1.5 s wait after a round, earlier when all answered; at most 2 challenge replies per server (the second round also asks a server that sent a challenge but whose answer to our reply was lost, while it has a reply left; fix MV15 2026-12-02); answers from strangers are dropped; servers silent while their address answered elsewhere get the single probe (128 at a time, 4 per address, 6 s more at most); after the pass the next query to those servers waits until 1.1 s after the last send; Quake 3 family: a third round asks the still silent ones getinfo (rule 5a). Case: `bulk-spacing`, `bulk-challenge-cap`.
 fix: the old pass sent 12 at once, then 10 a second per address; a big host now takes longer (70 servers on one address: about 28 s with the single probes).
9a. The pass reads answers between its sends (the event loop gets a turn after each server): a burst of sends must not add its own time to the pings. Measured 2026-12-02: list pings read 42 ms against 25 ms of a single probe, 30 ms with the turns. Case: hand `bulk_ping_test`.
10. Small lists: the single probe, 128 at a time, 4 per address; then the answered servers are asked again 64 at a time (at most 4000, 12 s) and the lower ping counts. (no case: timing)
11. Follow ups of a list pass (rules in 04-fake-filter): answers without extra data (not protocol 1 to 46) are asked again 1.1 s later (at most 500); GoldSrc servers that claim 8 or more players get one A2S_PLAYER count (64 at a time, at most 20000, 1.5 s, 3 tries with challenge). They start when the pass ends; the pass does not wait for them: the list settles and Scanning ends first, the rows are judged again when they end. A Quick refresh runs none (the old app asked each server alone there). (no case: the effects are cases of 04-fake-filter; app test fake_followups_test)

### a2s-info

12. A2S_INFO request: `FF FF FF FF 54 "Source Engine Query" 00`; with a challenge the 4 challenge bytes follow. The probe also sends `FF FF FF FF "details" 00` first (a WON server with a query limit answers that). Case: `a2s-challenge`.
13. Answer `FF FF FF FF 49`: protocol(1), name, map, folder, description (zero ended UTF-8), AppID(2 LE), players, max, bots, type, OS, password, VAC, version; then the extra data flag: 0x80 game port(2 LE), 0x10 SteamID(8), 0x40 SourceTV port(2) + name, 0x20 keywords, 0x01 game id(8). Case: `a2s-info-cs16`, `a2s-info-cs2-edf`, `real-a2s-goldsrc`.
14. AppID = low 24 bits of the game id when present, else the short field. Case: `a2s-info-appid-from-gameid`.
15. A reported game port goes into raw `gameport` (DayZ, Arma answer on the query port). Case: `a2s-info-gameport`.
16. No extra data byte at all: no-extra flag set. Case: `a2s-info-no-extra`.
17. Version text `VERSION (Pn)`; GoldSrc protocols 40 to 48 get the Half-Life table version after finishing (01-game-catalog versions); 49 (Xash3D) keeps its own. Case: `a2s-info-cs16`, `goldsrc-xash-proto49`.
18. Raw facts: appid, folder, desc, proto, version, name, vac, gameport; the game's `modeFrom` rule may give the mode. Case: `a2s-info-cs2-edf`.
18a. Without a mode the description is the mode (list, details, LAN), when it says more than the game: not a game name or keyword, not the folder or its mod name, not the start of the game's name ("Counter-Strike" of Counter-Strike 1.6); U+0001 dropped, 64 characters. Live 2026-12-03, Half-Life (Steam): 1213 of 4234 servers ("AutoMix", "Zombie Plague 5.0.8", "BaseQ.fr | Team DM"). (test `desc_mode_test`, case `real-a2s-goldsrc`)

### a2s-challenge

19. Answer `FF FF FF FF 41` + 4 bytes is a challenge: the same request is sent again with the 4 bytes; any other packet is no challenge. Case: `a2s-challenge`.

### a2s-details

20. Old answer `FF FF FF FF 6D`: address, name, map, folder, description, then players, max, protocol, type, OS, password; no-extra flag set. Then mod flag (1: link, download link, a zero byte, version int32, size int32, type, dll), secure, bot count, each only when bytes remain; a bot count above 0 is the server's own (certain); a cut tail keeps the record without it. Case: `goldsrc-details-won`, `goldsrc-details-steam`, `real-won-bots`.
 fix: the bot count was not read; a WON server of 7 bots showed "7 / 20" (the reference tool: "0 (7) / 20"). Player times of such bots are real (51:31:12 each: bots since the server start).

### a2s-live

21. Detail of a Steam server: A2S_INFO and A2S_PLAYER (`FF FF FF FF 55 FF FF FF FF`) first; collect 1.8 s for the first packet, then 0.9 s quiet. With a challenge: info `54`+challenge, players `55`+challenge, rules `56`+challenge for what is missing, collect 0.7 s quiet. Case: `live-a2s-challenge`, `real-a2s-players`.
22. No challenge and A2S_INFO answered: the old `players` (if A2S_PLAYER was not answered) and `rules` go out together. Case: `live-a2s-no-challenge`.
23. A2S_PLAYER answer `FF FF FF FF 44` count, per player index, name, score int32, time float32 seconds; the third column is the time `m:ss` or `h:mm:ss`. Case: `live-a2s-challenge`, `live-won-old-queries`.
24. A2S_RULES answer `FF FF FF FF 45` count(2) then name/value pairs; `sv_password` 1 locks the record. Case: `live-a2s-challenge`.
25. Type from the type byte: d Dedicated, l Listen, p HLTV; OS: l Linux, w Windows, m or o Mac. Case: `live-a2s-split-rules`, `live-won-old-queries`.
26. Arma 3: the required mods are a binary block in the rules; shown as readable lines instead of the raw rules. (no case: no recorded Arma 3 rules answer yet)
26a. Built in `query/arma3.dart`: chunks named (number, count), escapes 01 01, 01 02, 01 03; version 3 header (DLC flags, a hash per DLC, difficulty, AI, 3rd person, crosshair, flight model), else the mod table found by its structure; at most 64 KiB, 200 mods, names 80. The binary rules are replaced by the lines `mod 0` ("N required, M missing"), `mod N (installed|missing)` or `dlc N (...)`, `workshop ids`, `dlc app ids`, `dlc on server`, `settings`, `note` (cut list). Case: hand test `arma3_test` with a built packet (no recorded Arma 3 answer).

### a2s-split

27. Split answers `FE FF FF FF`: Source form id(4) total(1) number(1) size(2, 500 to 1500) data; GoldSrc form id(4) number*16+total(1) data. Parts are joined by number when all arrived; out of order is fine; compressed (id high bit) and incomplete answers are dropped. Case: `live-a2s-split-rules`.
27a. Compressed split answers (id high bit, bzip2) are joined and unpacked: Source form, number 0 carries the unpacked size (5 to 262144 bytes) and CRC-32 before the data; the size field of the header is there or not (old engines, CS:S "v34", have none: the data starts at 10 instead of 12); the unpacked answer must match size and CRC, else it is dropped. The decoder is bounded (output at most the given size, block at most 5/4 of it, 8 blocks). An uncompressed split answer without the size field (number 0 has `FF FF FF FF` at 10) is joined the same way. Measured: 87 of 280 CS:S servers answered A2S_RULES compressed, their Cvars were empty. Case: hand `a2s_compressed_test` (recorded packets of two servers), hostile streams `bzip2_hostile_test`.

### a2s-old

28. Half-Life (WON): only the old queries `details`, `players`, `rules`, one a second (1.1 s apart, each tried twice, 250 ms quiet); five packets within a second get no answer from a WON server with a query limit. Case: `live-won-old-queries`.
 fix: the detail shows version `P46` while the list shows `1.1.1.0 (P46)`; the rebuild uses the table in both.
 note (build): the table version goes into a detail whose version is a bare `Pn` (old `details` answer); an A2S detail keeps the server's own text (`live-a2s-no-challenge`).
29. A Steam server that gives no A2S answer gets the old queries too, the first after 1.1 s. (no case: covered by rule 28 and `auto-won-details`)

### q3

30. Request `FF FF FF FF "getstatus\n"`; a game with `probe: getinfo` sends `FF FF FF FF "getinfo xxx"`. Case: `q3-probes`.
31. statusResponse: the line after the header is `\key\value...`; each further line `score ping "name"` is a player; ping 0 = bot. Case: `q3-status`, `real-q3-ioq3`, `real-q3-players`.
32. Name sv_hostname, else hostname; max sv_maxclients; map mapname; folder fs_game; password g_needpass or needpass; description gamename, else version. Case: `q3-status`, `q3-status-et`.
 fix: Call of Duty servers say `pswrd` in statusResponse; the rebuild reads g_needpass, needpass and pswrd in both answers. Case: `q3-status-cod-pswrd`.
33. infoResponse: `\key\value` after the header line; players from clients, port from hostport, password needpass, g_needpass or pswrd. Case: `q3-info`.
34. Version: shortversion when it has a digit (CoD4X sends `-`, live fixture `callofduty4-cod4x`) plus `(Pprotocol)` (protocol, else com_protocol, cut to 9). Case: `q3-version-text`, `q3-status-cod`, `q3-status-urt`.
34a. The dotted number of version: not inside a word or number, a leading `v` or `V` allowed, one letter after it kept when no letter or digit follows (`JK2MP: v1.04mv` 1.04, `JAmp: v1.0.1.0` 1.0.1.0, `ET Legacy v2.80.2` 2.80.2, `SoF2Plus 1.00_gd9c` 1.00, `Q3 1.32c` 1.32c). Before, Jedi Knight 2 1.02 and 1.04, Jedi Academy, Elite Force and most SoF2 servers showed the protocol only and ET Legacy `v2.80.2` read 80.2. (test `q3_version_text_test`)
35. Mode: g_gametype (else gametype) through the game's `modes` table; without a table the Quake 3 names 0 to 7; a word stays as it is. Case: `q3-mode-names`, `q3-status-urt`, `q3-status-cod`.
35a. Return to Castle Wolfenstein: own `modes` table (5 Objective, 6 Stopwatch, 7 Checkpoint, 8 Capture and Hold; the Quake 3 names said "One Flag CTF"); rules `gamename` wolfmp and `version` iortcw besides `version` Wolf (its getinfo answer has no version, so the list dropped it). (no case: hand `rtcw-iortcw` in `test/uncovered_paths_test.dart`)
35b. Call of Duty: own `modes` table of its words (dm Deathmatch, tdm Team Deathmatch, sd Search and Destroy, re Retrieval, bel Behind Enemy Lines); Call of Duty 2 (live, 1.3 server: dm Deathmatch, tdm Team Deathmatch, sd Search and Destroy, ctf Capture the Flag, hq Headquarters); Call of Duty 4; Xonotic: no g_gametype, the first `qcstatus` field is the game type (dm Deathmatch, tdm Team Deathmatch, ctf Capture the Flag, ca Clan Arena, dom Domination, ft Freeze Tag, ka Keepaway, tka Team Keepaway, kh Key Hunt, lms Last Man Standing, ons Onslaught, as Assault, rc Race, cts Race CTS, nb Nexball, inv Invasion, duel Duel); Soldier of Fortune II; with a table, a word not in it stays as sent (a mod's own game type), a number not in it gives none. (no case: hand `cod-modes` in `test/uncovered_paths_test.dart`)

### q3-live

36. Detail: getstatus; every cvar is a rule; players with name, score and ping; no statusResponse within 1.8 s: getinfo, without a player list. Case: `live-q3-status`, `live-q3-getinfo-fallback`.
 fix: the old detail names the mode with the Quake 3 table even when the game has its own; the rebuild uses the game's table like the list. Case: `live-q3-urt-mode` (note).

### q3-colours

37. `^` plus a printable character other than `^` is a colour code; `^^` is no code. Names keep their codes; drawing and sorting strip them. Case: `q3-colour-codes`.
37a. `^x` with 6 or 3 hex digits is one code (ezQuake, DarkPlaces, Quake 3 mods: `^xF80`, `^xFF8000`). What is shown (rows, details, History, Recent, window titles, join and rcon dialogs, sorting, the Name filter) cleans a doubled code once first, as the Quake 3 browser draws it: `^^77AW` shows `AW` in colour 7 (53 of 888 Quake 3 servers); the one pass of rule 37 stays for the rest (fake rules). UT2004 master names lose the colour code 0x1B with its 3 colour bytes before the cleaning (it dropped 0x1B alone: "ÿTeamÿÿÿRockstar"). (test core `names_clean_test`, fixture `test/fixtures/assign/names-2026-12-02.jsonl`)
37b. `^` before a UTF-16 surrogate (an emoji) is no code: dropping both cut the emoji in half and the row could not be drawn (Flutter: "string is not well-formed UTF-16"). (tests core `names_clean_test`, app `names_clean_matrix_test`)
37c. `^c` with 3 digits is one code (Quake 4 colours: `^c999Quake^c9024` shows Quake4); fewer digits: the two character code. (test `names_clean_test`)

### qw

38. QuakeWorld: request `FF FF FF FF "status 23\n"`; answer `FF FF FF FF 'n'` + `\key\value` line, then `id frags time ping "name" "skin" top bottom`; name hostname, max maxclients, map map, password needpass > 0, version *version, description *gamedir, mode `mode` (list) or *gamedir (detail). Case: `qw-status`, `live-qw-status`.
 fix: the detail mode is `mode` too when sent, else *gamedir; the row took the folder ("qw") as its mode after a detail. (no case: hand `qw-detail-mode` in `test/uncovered_paths_test.dart`)

### q2

39. Quake 2: request `FF FF FF FF "status\n"`; answer `FF FF FF FF "print\n"` + `\key\value` line, then `score ping "name"`; under 12 bytes refused. Case: `q2-status`, `live-q2-status`, `q2-short`.

### d3

40. id Tech 4: request `FF FF "getInfo" 00 "PiNGPoNG" 00`; answer `FF FF "infoResponse" 00`, challenge(4), protocol minor(2 LE), major(2 LE), key/value pairs ended by two empty strings, then players id(1) ping(2) rate(4) name until id 32 (at most 64). Case: `d3-info`, `live-d3-info`.
41. Name si_name, map si_map, max si_maxPlayers, password si_usepass, mode si_gameType, version: the number of si_version (a leading V dropped) + `(Pmajor.minor)`. Case: `d3-info`, `d3-info-q4`.

### gs1

42. GameSpy 1 probe: `\info\` and `\basic\` to game port + 1. An answer counts when it starts with `\` and has hostname; game port = hostport, else query port - 1; gamename gives the game key. Case: `gs1-probes`, `gs1-info`, `gs1-info-noport`, `gs1-basic-only`.
43. Mod folder: gameId, else the first of active_mods (split at `;`, space, comma); only a plain token of 1 to 32. Case: `gs1-mod-folder`.
44. After the answer `\status\` is asked for the password (True or 1) and the mod (up to 6 packets, 0.5 s each, until `\final\`), and `gamever` when the answer had no version, and `gamename` when the answer had none (UT99 and Unreal send it only there, measured 2026-12-01). Case: `probe-gs1-password-fixed`; gamename: hand `old-masters`.
 fix: the old reader takes the late `\basic\` answer and stops, so password and mod are lost (`probe-gs1-password`); the rebuild skips answers to the earlier probes (a `\basic\` answer: only gamename, gamever, gamerevision, minnetver, location; UT99 469 sends gamerevision). The password value is `1` or `True` in any case, in every GameSpy 1 answer (detail and LAN too).
 note (build): a late answer is one identical to the accepted packet or one with only `\basic\` keys (gamename, gamever, minnetver, location, queryid, final); at most 2 are skipped.
44a. A GameSpy 1 password is "True" in any case or 1, in the info answer, the status answer and the rules of the details; a details answer whose password key comes in another packet than the host name is locked too. Live: two UT99 servers sent `\password\True`; row and details said no password. (core test `gs1_password_test`)
44b. Unreal Engine 1 colour codes in GameSpy 1 values (host name, players, rules): ESC and the three colour characters go before the code page guess (by byte when the value is no UTF-8, by character when it is). Live: 43 of 76 Unreal servers and 1 of 775 UT99 servers sent them; names showed the colour bytes as letters, some as Chinese. (core test `gs1_colour_test`)

### gs1-live

45. Detail: `\basic\\info\\rules\` + NUL and `\players\` + NUL on the query port, 0.7 s quiet. Every key once (first wins), without queryid, final and per player keys; players from `player_N`, `frags_N`, `ping_N` (N 0 to 4096) in N order; `team_N` and `deaths_N` when sent. Case: `live-gs1-players`.
46. Medal of Honor: Allied Assault on its game port answers the moh status first (native, below). Case: `live-moh-gameport`.
46a. The probe of a Medal of Honor: Allied Assault list row or link without a query port (or with the game port as query port) asks the moh status on the game port; the row keeps the game port as its query port. Live 2026-11-30 (1.11 server, LinuxGSM): GameSpy answers on game port + 97 (12300), game port + 1 is silent. (no case: hand `probe-moh-gameport` in `test/uncovered_paths_test.dart`)
 fix: the old probe asked GameSpy on game port + 1 and showed the row as no answer.

### ut2004

47. UT2004 engine games (source ut2k4): native query on game port + 1: `79 00 00 00 00` info, `79 00 00 00 01` rules; answers start `80 00 00 00`. Info: name, map, game type as compact strings from offset 18, then players, max int32. Case: `ut2004-native-info`, `live-ut2004-native`, `real-ut2004-native`.
48. Compact string: length byte (low 6 bits, bit 0x40 = more length bytes of 7 bits, bit 0x80 = negative), the text counts its 0. Colour marker 0x1B + 3 bytes is removed. Case: `ut2004-native-info`.
49. Rules: compact string pairs; ServerVersion is the version; GamePassword True or 1 locks the record in the detail too; Mutator lines are joined into rule `mutators`. Case: `ut2004-native-rules`, `live-ut2004-native`.
50. With a GameSpy query port given that is not game port + 1, `\status\` keys are added to the rules. (no case: needs two fake ports of one server)

### gs3

51. GameSpy 3 probe `FE FD 00 00 00 00 00 FF 00 00 00`; answer `00` + 4 id bytes + key/value pairs to an empty key; a first packet with `splitnum` skips 2 more bytes; hostname needed; gamename = game key; no hostport = query port. Case: `gs3-info`, `gs3-info-splitnum`, `gs3-nohost`.
51a. GameSpy 1 and 3 mode: `gametype` through the game's `modes` table (case blind); a value not in it stays as sent. Battlefield 2 `gpm_cq` = Conquest, Battlefield Vietnam and 1942 `conquest` = Conquest. (no case: hand `gs-mode-table` in `test/uncovered_paths_test.dart`)

### gs3-split

52. Detail request `FE FD 00 00 00 00 00 FF FF FF 01`. Split packets (index byte 14, 0x80 = last) sorted by index, at most 16; the first holds the rules (at most 400) then `01` and the player columns; each column `NAME_` 00, the first player number, values to an empty one; later packets continue columns; `02` (teams) is read the same way; `deaths_` when sent; at most 256 values per column; names cleaned, 64 at most. Case: `live-gs3-split`, `real-gs3-players`.

### ase

53. All-Seeing Eye: `s` to game port + 123; answer `EYE1` + length prefixed strings (the length byte counts itself): game, port, name, game type, map, version, password, players, max; rule pairs to an empty key (at most 500); players (at most 256): a flag byte, then name 1, team 2, skin 4, score 8, ping 16, time 32, two more; the team is kept. Port 0 = query port - 123. Case: `ase-info`, `live-ase`, `real-ase-players`.
54. Far Cry names lose `$` + one character colour codes. Case: `ase-farcry-colour`.

### native

55. Small families are one table row each: requests, how to tell each answer, the reader. Detail: the requests one after the other on one socket, 0.7 s each, 120 ms apart; no first answer = no result. Case: `native-requests`, `live-tribes2`, `live-nwn`.
56. Starsiege Tribes: request `62 00 00`; answer `63 00 00 62`, then Pascal strings (length byte not counting itself) game, version, name, dedicated, password, players, max, 2 bytes, mod, type, map. Case: `tribes-info`.
57. Tribes 2: `0E 02 01 02 03 04` (answer `10 ...`: query version, 12 bytes, name) and `12 02 01 02 03 04` (answer `14 ...`: mod, type, map, flags, players, max; flags bit 2 = password). Case: `tribes2-info`, `live-tribes2`, `real-tribes2`.
57a. The list probe of a Tribes 2 server asks both requests after the first answer: with the info answer only every row read 0/0 players and no map (23 TribesNext servers that day). (test `own_https_lists_test`)
58. Medal of Honor: `FF FF FF FF 02 "getstatus\n"`; answer has one more byte before `statusResponse`; players `ping "name"`; mode g_gametypestring, else g_gametype; password g_needpass or pswrd. Case: `moh-native-status`, `live-moh-gameport`, `real-moh-status`.
59. Neverwinter Nights: `BNXI 00 00` info, `BNES 00 00 00` server name, `BNDS 00 00` description. BNXR: port(2), 0xFC = NWN2, password(7), levels(8,9), players(10), max(11), PvP(13: none, party, full), pause(14), ELC(16), expansions(18: bit 1 XP1, bit 2 XP2), module (length byte); Enhanced Edition after it: 2 flag bytes, NWSync URL, hash, build. BNER: `U`, port, 0, name. BNDR: port, three strings with a 4 byte length (details, description, build), game type(2) into the NWN type names. The three game files match the reader's fact `game`; open: the list probe asks BNXI only, so list and LAN rows show the module as the server name. Case: `nwn-info-ee`, `nwn-info-169`, `live-nwn`, `real-nwn-ee`.
60. Odamex: int32 777123 (LE); answer int32 5560020, token(4), name, players, max, map, wad count and names (at most 32); players cut to max. Case: `odamex-info`, `live-odamex`.
60a. Savage: The Battle for Newerth: `9E 4C 23 00 00 CE` + 4 id bytes to the game port; answer `9E 4C 23 00 00 CF`, one byte, the 4 id bytes, then items `FF key FE value`, the last byte NUL (else no answer; 2048 bytes and 64 items at most, keys 32 and values 1024 characters). A NUL inside a value is dropped (real servers put one after `drx` and `time`). name, world = map, cnum = players (cut to cmax), cmax = max, pass 1 = password, gametype = mode, ver = version; every item but name and players is a rule. Colour codes `^clan N^`, `^` + 3 digits and `^` + a letter are removed from name, version and rules, blanks squeezed. The `players` item holds team lines only (`Team 1 (human)`, `--empty--`): no player list (no server with players seen). Case: `savage-info`, `savage-clan-colours`, `savage-cut`, `real-savage`.

### cube

61. Cube engine (Sauerbraten) on game port + 1: request the int 19522 (`80 42 4C`); the answer repeats it, then players, attribute count (5 to 16), attributes (protocol, mode, minutes left, max, master mode), map (64), description (128). Case: `cube-info`, `real-cube-1`, `real-cube-2`, `cube-wrong-echo`, `cube-many-attrs`, `cube-endless-string`.
62. Compressed int: one signed byte; -128 = 2 bytes LE follow; -127 = 4 bytes LE follow. Strings: ints to 0 through the Cube character table. Case: `cube-compressed-ints`.
61a. AssaultCube (family `acube`) on game port + 1: request the int 1; the answer repeats it, then protocol (1000 to 100000; version `MAJOR.MINOR (Pn)` from it), mode (the AssaultCube mode names), players, minutes left, map (64), description (128), max players, pong flags (bit 0 password); strings one int a character, the colour code 12 and the character after it dropped. (test `new_families_test`, real answers)
61b. Red Eclipse (family `recl`) on game port + 1: request the int 1; the answer repeats it, then players, the count of numbers (6 to 32), the numbers (game version, mode, mutators, seconds left, max players, master mode (4 = password), two more, version major, minor, patch, ...), map, description, branch, the player names (64 at most); Cube strings, colour codes (12 and the next character) dropped; version `MAJOR.MINOR.PATCH (Pn)`. (test `new_families_test`, real answers)
61c. Teeworlds and DDNet, protocol 0.6 (family `teeworlds`) on the game port: ten bytes FF, `gie3`, token byte 42; the answer ten bytes FF, `inf3`, texts ended by 0: the token (`42`, else no answer), version, name (120), map (64), game type (= mode), flags (bit 0 password), players, max players, clients (= players of the row), max clients (= max), then name, clan, country, score, is player per client (128 at most); 4096 bytes. 0.7 servers are not asked (their list rows stand, 03 rule 37b). (test `new_families_test`, real answers)
62a. A Cube string drops its colour codes: the character 12 (`
`) and the one after it. Live: 1 of 10 sampled Sauerbraten names showed stray digits. (core test `cube_colour_test`)
62b. Cube 2 sends a string's characters as signed chars: a value from -128 to -1 is the Cube character value + 256 (0x98 is character 152, `ø`), not `?`. Live: 152.53.160.233:28786 `økoyono` showed `?koyono`; the old app did the same. (core test `cube_colour_test`)
63. Protocol 1 to 100000, players 0 to 1024 (cut to max), master mode 4 = password; modes by number (Sauerbraten table). Case: `cube-info`.
64. Detail players by extinfo `00 01 FF` (only when players > 0, at most 64): header -1, version, error 0, then -10 (ids) or -11 (client, ping, name, team, frags). Case: `cube-extinfo`, `live-cube-extinfo`, `real-cube-extinfo`.

### openttd

65. OpenTTD: TCP to the game port, request `03 00 07`; answer packet size(2 LE, with the header) type 6, game info version 1 to 7 (fields by version: ticks, script, NewGRFs skipped, dates, companies, name, revision, password, clients, spectators, map size, landscape, dedicated); size must equal the packet length; 16384 bytes, 4 s. Case: `openttd-info-v4`, `openttd-info-v7`, `openttd-size-mismatch`, `live-openttd-tcp`.
66. A server that refuses TCP is asked by UDP find `03 00 00` (answer type 1 carries the same game info), 2 s. Case: `openttd-requests`.

### mcpe

67. Minecraft Bedrock: RakNet unconnected ping `01` + time(8 BE) + magic `00FFFF00FEFEFEFEFDFDFDFD12345678` + client id(8); pong `1C` + time + server id + magic + length(2 BE) + `MCPE;motd;protocol;version;online;max;id;level;mode;mode id;port4;port6`; U+00A7 + one character colour codes removed. Case: `mcpe-ping-layout`, `mcpe-pong`, `mcpe-rules`, `live-mcpe`.

### mc

68. Minecraft Java: TCP, handshake (varint id 0, protocol 765, host, port BE, next state 1) + status request; answer varint length, id 0, JSON (at most 1 MB) with version, players (online, max, sample names), description; 3 s. Case: `live-mc-java`.
69. The description (text or object with text and extra) is joined first, then colour codes removed, split into lines; the first two lines joined with two spaces. Case: `live-mc-java-motd-fixed`.
 fix: the old app trims each part before joining (line break and space lost: `live-mc-java`).

### ts3

70. TeamSpeak 3: no login ever. TCP 10011 of the machine must greet `TS3`; `use port=VOICE`, then `serverinfo`, then `quit`; answers end at `error id=N`; values unescape `\s` space, `\p` `|`, `\/`, `\\`; players = clients online minus query clients; 4 s, 32 KB. Case: `live-ts3-serverquery`.
71. A query port that connects but stays silent gives the row "TeamSpeak 3 server (IP)", version "query blocked"; answers kept 60 s, a silent server not asked again for 5 minutes. (no case: timing)

### zandronum

72. Zandronum query: `FF` (not coded) + int32 199, flags (name, map, max clients, max players, pwads, game type, iwad, force password, players), time; answer int32 5660023, time, version (cut at " on "), flags, then the flagged fields in bit order. Case: `zan-request`, `zan-info-plain`.
73. Answers may be Huffman coded with the fixed tree: first byte = padding bits (0xFF = not coded, over 7 = refused), bits from the lowest bit up, output at most 8192 bytes. Case: `zan-info-huffman`, `zan-request`, `real-zandronum`.
74. fix: the old app has no Zandronum detail query (empty result); the rebuild uses the same query for the detail. Case: `live-zandronum-none` (note).

### tpl

75. A query template (a protocol as data): transport udp, tcp or http (GET of a path on the server); request up to 64 bytes with escapes `\xNN \0 \n \r \t \\`; optional header the answer must start with; format kv (delimiter `\`, nul, newline, `;`, `,`, `|`, `=`, `/`) or json (dotted paths, depth 4, an array counts its items); fields name, map, players, max, password (1, true, yes, on), mode, version; port-offset -1000 to 1000. Case: `tpl-kv`, `tpl-json`, `tpl-unescape`, `live-tpl-tcp`.
76. Checks: transport, format, path `^/[A-Za-z0-9_.~/%?=&-]{0,100}$`, escapes, offset, delimiter, field keys `^[A-Za-z0-9_.\-\[\]]{1,60}$`, at least name or map, master-url http(s) without login (300 at most), master-path dotted name. Case: `tpl-validate`.
77. Limits: answer 64 KB, 400 keys, values cleaned to 200; 3 s per query; TCP reads until 1.2 s silence; HTTP no redirects, 10 s. Case: `live-tpl-tcp`.

### detect

78. An address of unknown game: one request at a time on the game port (or the given query port), game port + 1, + 10, + 123; 280 ms apart, 1.1 s after A2S (then `details`); the whole detection ends after 4.2 s. Case: `auto-order-silent`.
79. Order by port: 7000 to 7999 UT first (native +1, GameSpy +10, GameSpy +1); 19132 Bedrock first; 22000 to 22999 and 49000 to 49199 ASE first; 25565 to 25575 Minecraft Java first; 27960-27969, 28960-28969, 44400, 26000-26010, 22222 Quake 3 first; else A2S, details, q3, qw, d3, gs3, gs1, UT steps, Java, Bedrock, ASE; Tribes, Tribes 2, MoH, NWN last, then Zandronum and Odamex; 10666 to 10799 Zandronum and Odamex first (public Doom servers run up to 10777); a port in `data/port-hints.json` puts its family first (not 7000 to 7999). The program loads `port-hints.json` and `gamespy-names.json` of the shipped data; a table that cannot be read (no UTF-8, broken JSON, nested, over 4 MB, held) is left out and the start goes on, entries only text to text up to 100 characters. Case: `auto-q3-port`, `auto-order-silent`.
80. The first readable answer decides: native families by their answer and rules; A2S by rules, AppID, a `valve:mod=FOLDER` source of its folder, folder (unknown: its description is the game); 0x6D: protocol 46 or lower Half-Life (WON), else Steam; Q3 by rules (unknown: "Quake 3 engine" or its description); GameSpy by game name (`data/gamespy-names.json` names unknown ones), a GameSpy 3 answer by the games' rules first, then gamename, else gsgamename (F.E.A.R.), else the GameSpy 3 game of the asked LAN port when only one has it, else "GameSpy 3 game" (never the first GameSpy 3 game: SWAT 4 and Vietcong 2 showed as Armed Assault); data: rules for F.E.A.R., both Battlefronts and Painkiller, whose answers name no game (`detect_gs3_test`), Doom 3 `gamename` baseDOOM-1 (dhewm3) and Quake 3 `com_gamename` Quake3Arena (excessiveplus) (`detect_rules_test`); UT2004 needs info and ServerVersion (KF, RO by game type); a packet that starts with 0x00 but is no readable GameSpy 3 answer goes on to Zandronum. Case: `auto-q3-port`, `auto-won-details`.
80a. Add a game (08 G53) asks one typed address with the same pass (the packets of rule 78, at most 4.2 s) and keeps every readable answer of the pass, at most one per family, each with its family; nothing is sent to any other address. Case: hand `detect_all_test`.
81. Every operation on one server (probe, detail, detection, refresh, quick query of a join) waits for its slot: two start at least 2.5 s apart per address and query port; a list pass keeps the next one 1.1 s after its send (rule 9). Case: hand `budget` (`packages/rehlsw_core/test/budget_test.dart`).
 fix: the old app gated detail, detection and refresh only; the rebuild gates every single-server path in the core, not per caller.
82. A host name is resolved once (IPv4, 4 s); no address = no answer. (no case: needs DNS)

### text

83. Strings are UTF-8 unless the protocol is Latin-1 (Quake families, GameSpy, Tribes, NWN, UT2004). Case: `a2s-info-utf8`, `q3-status`.
 fix: a Latin-1 protocol carries raw bytes; each field is read by rule 94b, Latin-1 stays the last choice.
84. Every text of an answer is cleaned (control, format, separator, private use characters dropped; emoji joiners kept) and cut: name 120, map 64, mode 64, version 40. Case: `a2s-info-control-chars-fixed`.
 fix: the old A2S, Quake, GameSpy 1/3 and id Tech 4 parsers keep such characters (`a2s-info-control-chars`); only some families clean.
 note (build): raw facts and rule values are cleaned and cut to 500, player names 120, desc 200, folder 64; a stricter old cut stays. The drop table is the one of .NET 10 char categories.

### bounds

85. A short, cut or foreign packet gives no record and never an error; every read checks the end of the packet. Case: `a2s-foreign-header`, `a2s-info-truncated`, `a2s-rules-not-info`, `q3-not-status`, `q2-short`, `d3-cut`, `ase-cut`, `cube-endless-string`, `cube-many-attrs`, `openttd-size-mismatch`.
86. A detail collects at most 12 packets; a detection queue holds at most 2000 packets (more are dropped). (no case: flood)

### politeness

Every query path goes through the core's gates (`lib/src/query/gate.dart`), not per caller. Measured with a counting network (hand case `budget`).
87. One operation per address and kind at a time: a second caller joins the running one (five callers at once: one probe on the wire); a status probe while the detail of the same server runs takes the detail's answer. Case: hand `budget`.
88. Packets to a server: per address and port 12 in a row, then one a second; per address (all ports) 24 in a row, then 16 a second; a packet over the budget waits (never dropped). Not gated: this computer, the own network (09-lan), masters (03 rule 66). Reason: ioquake3 answers getstatus, getinfo, getchallenge and rcon of one address with a bucket of 10 and one a second, and drops the rest; host firewalls limit per source address. Case: hand `budget`.
89. Single probes of a list pass: at most 4 at a time per address, starts 200 ms apart per address (5 a second); the rest pass after the one-socket pass gets 6 s plus 750 ms per server of its busiest address (4 silent probes of 3 s at a time), 240 s at most. Case: hand `budget`.
 fix: 200 ms per server ended the pass early on a busy address; servers not yet asked were left out without a word.
 fix: the old pass let 4 probes per address run back to back: 70 UT99 servers on one address got about 250 packets a second, now at most 27; the pass takes about 28 s instead of 7.
90. Rcon packets use the same network and gate (12-rcon); nothing sends rcon without the user's Connect. (no case here: 12-rcon)
91. The record of a detail carries the query port it was asked on (the parsers see the game port address). Case: hand `budget`.
 fix (rebuild bug and old oracle, found 2026-11-27; cases live-gs1-players, live-cube-extinfo, real-cube-extinfo): a GameSpy 1 or Cube detail wrote the game port as the query port into the row, so every later query of a UT99 server went to the game port and got no answer ("The server did not answer." after Refresh).
92. A server tracked by the details band (06 S13) keeps the tracker's pace (its packets 12 in a row then 6 a second instead of 1; an A2S challenge is used again between ticks, a fresh one only when the server sends one or stays silent); every other query of it (probe, detail, list pass) takes the tracker's answer when it is at most 3 s old, nothing goes on the wire. Case: hand `budget`.
93. A UDP packet the system does not take at once (Windows: one send while the last is pending, send gives 0) waits its turn, 1 s at most, never dropped silently, in order (every UDP socket through `DatagramSender`). An error event of a UDP socket is dropped, never an uncaught error (core test `io_unreachable_test`). Case: `io_network_test` (loopback).
93a. Queries, LAN search and rcon are IPv4: an IPv6 server address or a name with only IPv6 addresses is "no answer"; the link is refused before any send, a socket error is never thrown out of the network layer. Masters over TCP and HTTP resolve as the system does (IPv6 included). (test `ipv6_host_test` in core)
 fix: the network ignored it and lost up to 9 of 10 packets of a burst (78 of 366 in a WON scan); the WON list came out short and different on every scan.

93b. A socket error on receive (Windows reports an ICMP error of an earlier send there, errno 1232) drops that read only; the socket keeps working and nothing is thrown. Every UDP socket of the core (queries, masters, rcon logs). fix: an unreachable listed server ended the whole list pass (a Dart program: the process). Case: `io_network_test`. A list socket that the system closes after an unreachable address (Windows, errno 1231) is opened again and the pass goes on (8 times in a row at most without a packet taken; any packet taken resets it, so 10,000 unreachable addresses in one pass do not stop it); the replaced socket is still read (answers to its packets come there), the 4 newest replaced ones stay open until the pass ends; measured 2026-12-02: one link-local address in a CS 1.6 sample closed it, 0 of 129 answered, 109 after the fix. A list socket that takes no packet any more is replaced too (the packet goes once more on the new one); a single query whose socket the system closed ends at once. fix: each packet waited 1 s on the dead socket; Rust without a key took 10 to 15 minutes and more for 1 to 97 rows, now 29 s for 155 rows.

## Limits

- Probe: 1.5 s x 2, 4 packets. Detail: first packet 1.8 s, then the family's quiet gap (A2S 0.9 s, q3 0.5 s, qw 0.4 s, gs1 0.7 s, gs3 0.6 s, mcpe 0.3 s), 12 packets.
- Spacing per server 2.5 s; old GoldSrc 1.1 s per query; detection 4.2 s; native 0.7 s per request.
- Wire: 12 packets then 1/s per address and port, 24 then 16/s per address; list pass 6 servers at once then 5/s per address, single probes 200 ms apart per address; rest pass 6 s + 750 ms per server of the busiest address, 240 s at most.
- TCP: OpenTTD 4 s / 16 KB, Minecraft 3 s / 1 MB JSON, TeamSpeak 4 s / 32 KB, template 3 s / 64 KB.
- Bulk: 1000 servers per second, 6 per address at once then 5 a second, 2 challenges per server.

## Data

- Request bytes per family: `native-requests`, `q3-probes`, `gs1-probes`, `a2s-challenge`, `openttd-requests`, `zan-request`, `mcpe-ping-layout`.
- `data/port-hints.json`: port to the family to try first. `data/gamespy-names.json`: GameSpy game name to a display name.

## Edge cases

- WON servers drop bursts: never more than one old query per second to them.
- DayZ and Arma answer A2S on a query port and name the game port in the extra data.
- Fake servers: answers without extra data, changing names (04-fake-filter); a challenge of 123456 is no sign today.
- Detail of OpenTTD invite rows (no address): nothing is asked (03-masters ottd).

## Acceptance

Golden data: `tests/golden/02-queries/`. Many packets are built to the wire formats above; `real-*` cases are answers of public servers, recorded through the old app's own query (one detail per server), with server names, player names, contacts and URLs replaced by placeholders of the same byte length (Zandronum: decoded, replaced, coded again). Parse cases feed `answer.bin` with the given source address and ping 25; live and probe cases run a fake server that answers the listed requests with the listed files and compare the requests sent (in order) and the result; ping is not compared. Timing cases (`bulk-*`, `probe-retry-once`) measure real sends on 127.0.0.1 and 127.0.0.2 with the tolerance stated in the case.
94. Text of a packet: valid UTF-8 is UTF-8; other bytes are read as an old code page, chosen by byte structure and scores. A guess (nothing in the packet names the code page), never an error; Windows-1251 needs word shape (no capital after a small letter inside a word), else a German pair such as `öß` in `Größe` reads as Cyrillic; at most one character per byte, the input cut to 4096 bytes, work linear in it. Tables from `tools/core/legacy_tables.py`. (core test `legacy_text_test.dart`)
 a. Structure: for each double byte page, GBK (Chinese), CP949 (Korean), CP932 (Japanese), CP950 (Traditional Chinese), every high byte is part of a pair the page maps (CP932 also takes single half width katakana 0xA1 to 0xDF, worth 0 points); a page that fails is out.
 b. Score per character: 3 when it is among the 256 most frequent of its language, 2 among the 1024 (Korean 512), 1 when it is in the common part of its standard (GB 2312 level 1 and signs; KS X 1001 Hangul and signs; JIS signs, kana and level 1 kanji; Big5 frequent hanzi and signs), else 0. A pair whose second byte is ASCII followed by an ASCII letter scores 0 (a Latin word going on). A page counts with at least 1 point per character on average; the highest total wins, a tie keeps the order GBK, CP949, CP932, CP950. Strong: at least 2 points per character on average and three quarters of the characters frequent.
 c. Cyrillic against Chinese: Windows-1251 wins over the page when the bytes look Cyrillic (most high bytes its letters, two side by side), are word shaped (every high byte a letter, no capital after a small letter inside a word) and the page is not strong.
 d. No page counts: the result of 2026-11-28: GBK when every high byte is in a pair and half the pairs are GB 2312 level 1 or signs (Windows-1251 instead when the bytes look Cyrillic and word shaped), else Windows-1251 when they look Cyrillic, else Windows-1252.
 e. "Look Cyrillic" also needs that byte 0xDF (German sharp s, Cyrillic capital Ya) seldom follows a small letter: at most one in four high letters. Live: LAN servers named "Groesse" with umlaut and sharp s (Windows-1252) of BF1942, MoHAA and CoD2 read as Cyrillic; 1007 recorded Cyrillic names of the Internet lists read the same as before. (core test `legacy_text_test.dart`)
 f. "Look Cyrillic" also counts words spelled out letter by letter: a high letter followed by one to three blanks or dashes and another high letter, three such pairs stand for two letters side by side. Measured on 1007 recorded Cyrillic names (as Windows-1251 bytes): 13 more read right, none read otherwise than before; the Western cases stay. (core test `legacy_text_test.dart`)
 Limits: one or two character names stay a guess (a tie keeps GBK); a page made only of rare characters reads as Windows-1252.
94b. Latin-1 protocols (rule 83): each field is read after the packet is split (key, value, player line, string), by rule 94 with Latin-1 instead of Windows-1252 as the last choice. Quake 3 engine families (q3, moh, savage): a pair never ends in `^`, colour codes stay. Quake charset families (qw, q2: bytes 0x80 to 0xFF are the coloured copies of 0x00 to 0x7F; nothing in this spec drew them before, they stay Latin-1): UTF-8 only with two characters at U+0800 or above and no C1 control; a page only when strong with two frequent characters, and when every high byte is a coloured letter, digit or space, only when every character is among the 256 most frequent; no Cyrillic guess; else Latin-1 as before. (core test `legacy_text_test.dart`)
95. UT2004 engine games (list source `ut2k4`) in the list: their masters list the native query port (game port + 1), where only the engine's own query answers; GameSpy answers on game port + 10. The list probe sends the native info request and the GameSpy probes and reads either answer; a native answer gives name, map, game type, players (colour marks removed from name and map), the game port is the answering port - 1, no status round follows. Measured 2026-11-28: 710 listed, 536 answered (before: GameSpy only, 2 shown). (core test `ut2004_list_test.dart`)
96. UT2004 engine details: after info and rules the native players request (`79 00 00 00 02`) is sent; each answer packet (0x80, number 2) holds id, name, ping, score, stats id per player; at most 256, names once, a cut packet keeps the whole players. (case `live-ut2004-native`, `real-ut2004-native`, core test `ut2004_list_test.dart`)
