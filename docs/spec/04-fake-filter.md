# fake filter

## Purpose
Keep invented servers (farms, mirrors, dummies, padded lists) out of the server lists. Never hide a real server. Every hidden server keeps a reason the user can see.

## Behaviour
Rule ids F1 to F21; cases in brackets (`tests/golden/04-fake-filter/<case>`).

### Invariants
Invariants that hold for every server list (client and feed).
- I1: the game of a row is decided by the server's own answer, never by the list alone. Open decision: a Steam API row may show before its answer (no case: areas 02, 03).
- I2: a real server is never left out as fake; a fake that slips through is the lesser error. Decided 2026-11-19 for every game. Narrowed 2026-11-20: GoldSrc above 32 slots (not HLTV) is fake even when stable; a server that calls itself "This is a dummy ... server" is fake. [i2-real-servers-stay, goldsrc-slots-33, name-dummy-self, observer-judge]
- I2 consequence: a threshold measured on one game must not drop servers of another game unchecked. Today one set for all games; light server lists skip the farm rules (F11). [doom-lists-no-farm-rule]
- I3: same answers give the same game, independent of timing and order (no case: areas 02, 09).
- I4: every left out server has a reason the user can see [hidden-servers-report]. Rows dropped by identify checks (folder, app id, sample) are only logged: open decision (no case: area 03).
- I5: a server is asked on its query port (no case: area 02).
- I6: no server is asked often or fast enough to ban us: the fake filter adds at most two rechecks (the second only after a change, F7b) and one player list per server and refresh (F7, F9) (no case: timing, see Limits).
- I7: every parser of foreign data is bounded (see Limits) [blacklist-limits, banlist-hand-line, service-fake-count].
- I8: old protocols are as good as new ones: WON answers (protocol 46 and lower) are never rechecked for missing extra data (no case: needs live answers).
- I9: backend and client build every list with the same rules; the client works without the backend (no case: one rule module, its cases run on it directly).

### Items
- F10: the rules see per server: host, port, name, players (bots included), slots, bots, GoldSrc flag, no-engine flag. [item-of-answer, item-of-row]
 - GoldSrc: protocol 40 to 48, or Steam app 10, 20, 30, 40, 50, 60, 70, 80, 100, 130 (whatever the version text).
 - No engine: game name starts with "Half-Life", protocol 0, version "P0" (trimmed). Evidence only, no rule uses it.
 - From a list row: players text "humans (total) / slots": players = total, bots = total - humans (at least 0); colour codes stripped from the name.

### List rules
Judged over all rows of one list at once. The first rule that fires gives the reason.
- F7: mirror (see Mirrors). Reason "answers as other servers (name and map change at every query)". [mirror-two-changes]
- F6: a name matching `^\s*this is a dummy\b.{0,40}\bserver\b` (ignore case). Reason "calls itself a dummy server". "Dummy Server" and the like stay (real names in ARK, Valheim). [name-dummy-self, name-dummy-lead-space, name-dummy-plain, name-dummy-word, name-dummy-too-far]
- F1: more than 60 rows on one host (host ignoring case). Reason "farm: N servers on one address". [farm-size-61, farm-size-60]
- F2: more than 30 rows on one host and their human players (players - bots, at least 0) sum to 20 or more per row. Reason "farm: N servers with P players on one address". [busy-farm-31, busy-farm-30, busy-farm-bots]
- F1a: F1 and F2 fire only for an address whose sample says farm; an address nobody sampled is never hidden. The sample: 8 of its ports (spread over its ports) asked once by A2S, at most 600 addresses per list, only when the scan asks servers (never the backend); the answers of rows already asked count as the sample without a packet (more than 3 answered). Under 3 answers prove nothing: kept. Farm: half or more answer under a name unlike the list's (names alike: equal, one the start of the other, or half their letter pairs shared) and those ports, asked once more, change their names again (mirrors) or are three quarters empty; half or more are copies: the name of a server on an address under the farm size, held by at most 3 such addresses, or held by more while it claims 2 or more players, all bots (relays); a name held by more addresses with real or no players is a default or shared name, no copy; half or more generated names (03 rule 42 tokens). Full servers are no sign (busy real hosts at prime time). Else the address is real and keeps every row. Measured 2026-12-02 (Web API rows, 10 farm-size addresses per game): DayZ 8 relay addresses go, 2 stay (1 farm of 230 slot servers with names not seen elsewhere: the lesser error); ARK 10 Chinese hosting addresses stay; CS2 7 go (empty servers under rotating names), 3 stay (2 hosting addresses, 1 of empty servers under a name 23 to 27 other addresses hold); CS:Source 10 go; CS 1.6 8 go (names change at every query), 2 slip (1 silent, 1 with stable names). Recorded: `packages/rehlsw_core/test/fixtures/valve/farm-samples.tsv` (column `elsewhere`: the number of small addresses holding the answer's name; `bots`). The verdicts live for the session (20000 addresses). Rows of farm-size addresses go last in a list, so a cut for size drops them first. Hand `farm-check` (`packages/rehlsw_core/test/farm_check_test.dart`).
- F1b: A row without address (OpenTTD invite only) is judged by the rules without address only (mirror, dummy, slots): grouped by the empty host, 294 invite only servers were one "farm" and hidden. (test `openttd_invites_test`)
- F3: GoldSrc with more than 32 slots, name not matching `HLTV|SourceTV|\bGOTV\b` (ignore case). Reason "M slots (more than GoldSrc can have)". [goldsrc-slots-64, goldsrc-slots-33, goldsrc-slots-32, goldsrc-slots-hltv, goldsrc-slots-source]
- F3a: a TV relay is also known by its server type: A2S or `details` type `p` (HLTV, SourceTV); F3 and F4 skip it whatever its name. The flag is kept in the server cache. Live: 4 of the 8 Half-Life rows F3 marked were HLTV relays with 128 slots named like their game server. (hand case `fake_hltv_test`, app `realdata_cache_test`)
- F4: slots above 0 and players above slots + 4, name not a TV relay (as F3). Reason "P players on M slots". [over-slots-37-32, over-slots-36-32, over-slots-sourcetv, over-slots-gotv, over-slots-no-max]
- F5: the same name (exact) 20 or more times on one host, at least half of those rows with 0 players. Reason "same name N times on one address, mostly empty". [same-name-20, same-name-19, same-name-busy, same-name-two-hosts]
- F8: order: mirror, dummy, farm, busy farm, GoldSrc slots, players over slots, same name. [order-farm-before-slots, order-dummy-before-farm, order-slots-before-over]

### Mirrors
- F7: every answer of a scan or a single query is noted per host:port (name, map). Name and map both different from the last answer, within 3 minutes of it, is one change. Two changes = mirror. Only the name or only the map changing is no change. [mirror-two-changes, mirror-one-side]
- F7a: the two changes must be in a row: an answer that is no change, or comes 3 minutes or more after the last, counts from 0 again (the old app kept the count for the session, so a real server with a timer in its name, as live `respawn.romanii.ro` "(22:20) ...", was hidden after refreshes over two map changes). (no case: core test follow_ups_test)
- F7: an answer with an empty host, port 0, empty name or empty map is not noted. [mirror-recheck-and-bad-input]
- F7: recheck: a scan of 2 or more servers asks the answers without extra data again 1.1 s later (not protocol 46 or lower, name and map not empty, at most 500); name and map both different marks a mirror at once. [mirror-recheck-and-bad-input]
- F7b: the first answer can be a whole pass old (40 s on Half-Life), so one change at the recheck proves nothing: a server whose recheck answer changed name and map is asked once more 1.1 s later, and only a second change (name and map both different from the recheck answer) marks it. Live: the timer server `respawn.romanii.ro` changed map between its pass answer and the recheck and was hidden by the one-change recheck. (no case: core test follow_ups_test)
- F7: notes live for this session only; more than 50000 notes clear the table. (no case: memory bound)

### Second stage
- F9: player count not believable: 8 or more players claimed, the player list has 1 or more entries, 4 times the list is at most the claim. An empty list proves nothing. The server stays (I2); only its count is marked. [p1-player-count]
- F9: asked once per refresh for GoldSrc and Source servers claiming 8 or more (protocol 0 or 7 and up), scans of 2 or more servers only, at most 20000, 64 at a time, 1.5 s each. (no case: network)

### Window
- F11: Hide fake servers: Internet tab only, setting `srv.hideFake`, on by default. With the backend lists on, fakes are always hidden and the box is not shown. [window-hide-fake]
- F11: hidden fakes = rows judged by F1 to F8 over the whole list, plus those the scan left out before (count only). Light server lists skip F1 and F2: Doom, Doom II, Odamex, Zandronum, Cube 2: Sauerbraten (one host runs 150 real servers), Teeworlds. Light lists skip the same name rule F7 too: official DDNet hosts run 68 and 49 empty instances of one name ("DDNet RUS - Novice"), 155 rows were marked. [doom-lists-no-farm-rule, window-hide-fake]
- F11: unticking the box while fakes were left out asks the list again (left out rows were never kept). [window-untick-hide-fake]
- F11: the count shown is the fakes matching the game and filters plus the left out count ("N servers (M fake hidden)", area 05). [window-hide-fake]
- F11: Steam API rows judged fake are never asked; a row a community master lists too is asked and judged by its answer. (no case: scan flow, area 03)
- F11: rows of a cached list judged fake by a newer rule are dropped when the list is shown, their count added. (no case: window flow)
- F20: "(M fake hidden)" opens Hidden servers: counts per reason, busiest addresses, every hidden server with players, slots, bots and reason; a text file only on export. A list from the cache has the count only. [hidden-servers-report]

### Curated blacklists
- F12: files in `data/blacklists`, Steam server browser format: lines `"addr" "ip:port"`. `ip:port` one server; `ip:0` the whole IP; `a.b.c.0:0` the whole /24. IPv4 only; anything else skipped. [blacklist-parse]
- F13: a list belongs to one Steam app and applies only to lists of that app: the number after `\appid\` in the list key, digits only, no prefix match. [blacklist-app-of-key]
- F13: shipped: `css-dennis.txt` for app 240 (CS:Source), reason "on the blacklist of Dennis (CS:Source)". A server is listed when its game port or its query port is on the list. [blacklist-shipped]
- F13: blacklisted Steam rows leave the list (counted as fakes) also when a community master lists them; community answers of that app on the list are dropped too. (no case: scan flow)
- F13: the backend may hold an edited copy of a list (admin page); the copy wins until removed. (no case: backend admin, area 15)

### Backend lists
- F14: before a list goes out the backend drops rows and community addresses that are banned (ban list) or on the curated list of the list's app; dropped rows add to the fake count, dropped addresses do not. The allow list wins over both. [service-blacklisted-rows, service-banned-and-allowed]
- F15: a Steam API list (`api:` key) drops rows whose app id (above 0) or folder (not empty) differs from its filter; not counted as fakes. [service-own-app]
- F16: then F1 to F8 run over all Steam rows of the game (one row per query address); a row whose address a community list holds stays; the fakes leave, their number is added to the list's count. [service-without-fakes] Since F1a the backend hides no farm-size address (it asks no server); their rows go last.
- F16: a Steam list over 100000 rows is judged whole first, its fakes dropped and counted, then cut to 100000 (a farm cut below 60 rows must not pass as real). (no case: needs 100000 rows)
- F21: the client gets per list only the count of fakes (`f`, 0 to 1000000, lists with rows only) and shows it as left out. [service-fake-count]

### Ban list
Backend only. Proven fakes and hand entries, applied in F14.
- F17: hand list `banlist-manual.txt` and allow list `banlist-allow.txt`: one entry per line, `ip` or `ip:port`, then a reason after a blank or tab; `#` comment; dotted IPv4 only, port 1 to 65535. [banlist-hand-line]
- F18: an allow entry (port or whole IP) wins over every ban and curated list. [banlist-allow-wins]
- F18a fix: a look time or a last proof after the current time (the clock was set back, or ran ahead once) counts as due: the server is looked at again, so a ban never stays because of a wrong clock (I2). (no case: `packages/rehlsw_core/test/qa_clock_jump_test.dart`)
- F18b fix: a last proof after the current time counts from now at the next prune, so a ban whose proof lies in the future (a clone or made up time ban, which a clean look does not lift) still ends 30 days later, not years later (I2). A clock jump between the three queries of P6 proves nothing (a uniform shift). (no case: `packages/rehlsw_core/test/qa_review_clock_ban_test.dart`)
- F18: `banlist.tsv` starts with `# reHLSW ban list v2`; a file with another first line is dropped whole (older proof rules) and its servers are observed again. [banlist-allow-wins]
- F18: one entry per ip:port; the whole IP when 3 or more ports of it are proven and none of its ports looked clean; roster clone bans never make a whole IP. [banlist-whole-ip, banlist-clone-bans]
- F18: a ban is proven again every 7 days while listed; a clean look (three stable answers with rules and players) lifts it at once, except clone and made up time bans; an entry ends 30 days after its last proof; an address is observed at most every 6 hours. Cases run on a simulated clock: proof times are set days before now. [banlist-lifetimes, banlist-clone-bans]
- F18: unban on the admin page takes the observer entry out and adds an allow line ("ip:port unbanned DATE (reason)"); the observer never bans it again. Hand and allow text is saved as typed; lines that are no entry are counted and ignored; over 1000000 characters is refused. [banlist-unban-allow]

### Backend observer
Backend only, read-only queries (A2S_INFO three times 4 s apart, A2S_RULES, A2S_PLAYER), 1.5 s each.
- F19: candidates: GoldSrc protocol 40 to 48 with more than 32 slots, or 32 slots and 31 or more players. [observer-suspects]
- F19: P2 mirror: name and map both change between answers 1 and 2 and between 2 and 3; a lost answer proves nothing. P3 slots: type not HLTV (`p`), more than 32 slots and name or map changed within the three answers; slots alone are no proof. [observer-judge]
- F19: clean: three stable answers with rules and players listed. Rules hidden, an empty player list or F9 are evidence only, never a ban. [observer-judge]
- F19: P4 full farm, P5 roster clone, P6 made up player times (full farm 7+ servers, 20+ claimed, clone 10+ players, 5+ scored, score slack 2, join slack 30 s, names on 40+ servers ignored, times 5+ players, gap 20 to 180 s, slack 5 s, count gap 5). [observer-full-farm, observer-roster-clone, observer-made-up-times]
- F19 P4: pattern: 7 or more servers on one IP, 80 % of them 20+/32 by query while Steam lists 0 to 2 players for them. Proof per server: rules hidden and either a player list where nobody has under 10 frags or under 10 minutes, or no list and the old answer naming 0.0.0.0; or no list, rules hidden, 20+ by query and Steam 0 to 2. Rules shown or a low claim: no proof. [observer-full-farm]
- F19 P5: two servers show the same session when 10+ players and 80 % of the smaller list agree in name, score (within 2) and join time (within 30 s, by the query time), 5+ of them scored; servers with bots, HLTV, generic names and names on 40+ servers are left out; each group keeps its lowest address, the others are banned. [observer-roster-clone]
- F19 P6: three player lists a minute apart; proof when in both pairs 80 % or more of 5+ players are neither longer connected by the gap (slack 5 s) nor newly joined, not all short by the same amount (a hang), and query, list or Steam counts disagree by 5+; a padded real server keeps its real times and is not banned (I2). [observer-made-up-times]
- F19: the observer reads A2S_INFO (0x49, the old 0x6D with its address) and A2S_PLAYER (count, lowest score, shortest time); a cut packet gives the whole entries before the cut, a cut info answer nothing. [observer-parsers]
- F19: runs a minute after start, after each GoldSrc refresh, every 30 minutes. (no case: timing)
- F19 pass: over the rows of one game's lists as sent (F14 to F16) plus the listed rows the observer banned (to prove them again); one row per query address; no other address is asked. Entries 30 days past their last proof are pruned first; the ban list is saved at the end. (no case: timing)
- F19 pass 1: P2, P3: suspects that are due (F18), new suspects before renewals, at most 3000; one full look each. (no case: timing)
- F19 pass 2: P4: IPs with 7 or more GoldSrc rows and the whole IP due, new farms before renewals (IPs with half or more of their rows banned last), at most 600 IPs; one A2S_INFO query per server (up to 3 tries with challenge); an IP that fits the pattern gets a full look per server. (no case: timing)
- F19 pass 3: P5: rows with 5 or more players on Steam that are not banned or due, at most 3000; one A2S_INFO and one A2S_PLAYER list each (up to 3 tries with challenge). The 6 hours of F18 bind the looks of P2 to P4, not these lists (clones are only found when both lists come in the same pass). (no case: timing)
- F19 pass 4: P6: of those, the GoldSrc rows with 5 or more players listed and not banned; two more A2S_INFO and A2S_PLAYER lists 60 s apart. (no case: timing)
- F19 pass limits: 32 queries at once; 15 minutes per pass, what has not started by then is skipped. (no case: timing)

## Limits
- Mirror notes 50000 (then cleared); recheck 500 servers, 1.1 s after the scan.
- Player list check 20000 servers, 64 parallel, 1.5 s each.
- Blacklist file 4000000 characters, 200000 entries.
- Ban list 200000 entries; `banlist.tsv` read up to 64 MB; hand and allow lists 1000000 characters; reasons and evidence cleaned, at most 400 characters, tabs and line breaks become blanks.
- Backend list 100000 rows per list, 64 lists, fake count 0 to 1000000.

## Data
- Reason texts are exact (see List rules); a blacklist hit uses the list name.
- `banlist.tsv`: header line, comment line, then `ip\tport (0 = whole IP)\treason\tfirst\tlast\tevidence`, times ISO 8601 UTC.
- Setting `srv.hideFake` (bool, default on).

## Edge cases
- Real hosts with series of alike names (10 to 15) or up to about 45 servers on one IP: no rule fires (F1, F5).
- Reserved slots and lowered slot counts give 1 or 2 players over slots: F4 allows 4.
- More bots than players ("-20 (0) / 32"): players 0, bots 20, never negative. [item-of-row]
- HLTV, SourceTV, GOTV relays take up to 255 slots.
- Servers with an invite code and no address (OpenTTD) are never judged by address rules. (no case: window flow)
- A UDP load balancer in front of several real servers looks like a mirror (known, watched).
- Spoofed answers could make a real server look like a mirror; three answers in a row lower that.

## Fixes and open points
- fix: the no-engine flag is computed but unused; keep it as evidence only.
- open: clients with their own Steam key get no ban list (`/v1/banlist` planned).
- open: Source games, DayZ and the 31/32 pattern of other games are not observed.
- open: thresholds per game or engine (one set today, measured on CS 1.6, CS:Source, CS2, DayZ).

## Acceptance
Golden data: `tests/golden/04-fake-filter/`.
Each F rule passes its cases exactly, reason texts included. I2: no case of a real server is judged fake.
