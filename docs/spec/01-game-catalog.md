# game catalog

## Purpose

Every game the program knows is data: how its servers are asked, where its lists come from, how an answer is recognised, how it is joined. No game is code.
Users add and change games with their own YAML files; the program writes new games of the user into one of them.

## Behaviour

### effective

1. The catalog is built from these files in this order; a later file changes only the fields it names: shipped `data/games/index.yml` and the files it lists (index order), `usergames/index.yml` and the files it lists (data folder), `games_user.yml` (data folder, wins). Case: `catalog-effective`, `user-files-merge`.
2. The shipped data builds the catalog of 172 games in `index.yml` order. Case: `catalog-effective`, `catalog-summary`.
3. The shipped files load without one problem. Case: `shipped-files-clean`.
4. A game has: key, title, family, lan ports, keywords, join args, source (masters), folders, protocol range, join template, icon, steam app, priority, probe, query ports, strict, match, names, modes, versions, builds, launchers, download, fetch, config, redist, heading style, query template. Case: `check-new-game-full`.
5. Defaults of a new game: family goldsrc, keywords = the title in lower case, protocols 0 to 255, everything else empty. Case: `user-files-merge` (hutmod).
 note (build): the fix covers every game without `query:` (the 3 OpenRA games, doom, doom2).
 fix: a game without `query:` gets family goldsrc (the 3 OpenRA games), so its detail sends A2S to an OpenRA server; the rebuild gives such a game no family and sends nothing.
6. `hidden: yes` removes a game; `hidden: no` in a later file brings it back. Case: `user-files-merge` (ark_evolved), `check-hidden`.
7. A changed file is picked up while the program runs: the stamp (time and size of `games_user.yml`, of up to 500 `usergames/*.yml`) is compared at most every 3 s. (no case: file watching and timing)
8. One build at a time; listeners of "games reloaded" drop what they built from the games (icons). (no case: threading)

### masters-section

9. `master-lists:` (shipped files only) holds the shared default master lists won2, dpmaster, gamespy, ut2k4, steam; an entry is `host` or `host:port[+port]`, kept as `host/port`. Case: `master-lists`.
10. `masters:` at the top of a user file holds the user's master slots (03-masters, user-masters); the section of the last file that has one wins as a whole. Case: `check-user-masters`, `user-files-merge`.

### validation

11. Every problem names file, line, character and a short text; the program shows all problems of one load and logs them. Case: every `check-*` case.
11a. The app shows the problems of the start's load once in the window "Game files" (660 wide): "Something went wrong.", File, Where (line and character, else "somewhere in the file"), Problem, the log of every problem (at most 500), Open folder (usergames) and Close; never in check runs. The red box and the live reload: 11b, 11c. (test `game_file_problems_test`)
11b. Each problem keeps the source line of its place (at most 200 characters around the character) and names the character ("TAB", "space", "no-break space", "end of line", `"x"`); the window shows "line L, character C - OFFENDER", the line on a dark band with the character in a red box, and "N more problems, see the log below." (test `game_file_problems_test`)
11c. Changed user game files (`games_user.yml`, `usergames/*.yml`, at most 500 files by name, time and size) are read again while the program runs: the new catalog is built on the UI isolate and takes the place of the old one in one step; new problems show the "Game files" window again. (test `game_files_reload_test`)
11d. The marked character of the "Game files" window (11b) is readable in every look: its colour is white or black, whichever reads better on the red box. Before, it took the text colour, black on dark red in the Windows themes (2.5:1) and below 4.5:1 in every other look. (test `game_files_mark_test`)
12. A wrong field is reported and skipped; the rest of the game stays. Case: `check-bad-steam` and the other `check-bad-*` cases (entries still present).
13. Unknown fields are reported with the list of known ones: game level, `query:`, `join:`, `identify:`, `template:`. Case: `check-unknown-field`, `check-unknown-query-field`, `check-template`.
14. Unknown top level entries are reported; allowed: games, master-lists, masters, join-templates, rcon, addons, icons, launchers, version. Case: `check-top-level-unknown`.
15. `games:` must be a block of games, each game a block. Case: `check-games-not-block`, `check-game-not-block`.
16. A key the shipped files do not know needs `title:` to become a new game, else it is refused. Case: `check-new-without-title`.
17. (dropped 2026-12-02, code and cases removed 2026-12-08: no content packs, 15 B42) A content pack file may not carry `masters` or `master-lists`; a pack `templates/` file only data sections.
18. Field checks:
 - `steam:` a positive whole number. Case: `check-bad-steam`.
 - `download:` `https://` + host (letters, digits, dot, dash; up to 101) + path (up to 200). Case: `check-bad-download`.
 - `fetch:` `github:OWNER/REPO/ASSET[@TAG][#SHA256|#MD5]` or `url:https://HOST/PATH#SHA` with HOST from the allowed direct hosts. Case: `field-fetch`, `check-bad-fetch`. Read for old files only: the program downloads clients from gamedownloader files alone (08 G24, G61); the field is not in the usergames example.
 - `config:` 1 to 4 programs, up to 4 folders deep, ending `.exe`, no `..`, no drive, 120 characters at most. Case: `field-config`, `check-bad-config`.
 - `redist:` 1 to 6 names of `data/redist`. Case: `field-redist-keys`, `check-bad-redist`.
 - `heading-style:` caps-colon, caps, plain or plain-colon. Case: `check-bad-heading-style`.
 - `query: lan-ports:` ports 1 to 65535 and ranges `a-b` with b - a under 2000. Case: `check-bad-port`.
 - `query: protocols:` `a-b`. Case: `check-bad-protocols`.
 - `query: query-ports:` 1 to 4 items `+N`, `-N` or `N`, N 1 to 65535. Case: `check-bad-query-ports`.
 - `identify: priority:` a whole number; `strict:` yes/true/on/1. Case: `check-bad-priority`, `check-new-game-full`.
 - `join:` a block (args, template); `args` a text split at spaces, or a list. Case: `check-join-not-block`.
 - `modes:`, `versions:`, `builds:`, `launchers:` blocks of `key: text`. Case: `check-modes-not-block`.
 - `query: template:` transport, request, header, format, delim, master-url, master-path, port-offset (whole number), fields; its content is checked as in 02-queries tpl. Case: `check-template`.
 - `masters:` a text (`valve:appid=440`, `won2` ...) or a block with exactly one of dp, qwm, q2m, d3m, gamespy (`KIND+` appends). Case: `check-masters-two-kinds`, `check-masters-unknown-kind`, `check-gamespy-no-pairs`.
19. `masters:` blocks become source texts: dp, qwm, q2m, d3m lists `KIND:host/port[/arg],...`; gamespy with one pair `gs1:name:key`, several `gsm:name:key;name:key`. Case: `check-gamespy-pairs`, `check-new-game-full`.

### yaml

20. The files are a safe YAML subset: blocks by indentation with spaces, `key: value`, `- item`, one line lists `[a, b]`, quotes (single quotes keep backslashes, `''` is a quote), `#` comments (line start, or after a space outside quotes). Everything is text. Case: `yaml-basics`, `yaml-hash-in-text`.
21. Refused with a message at line and character: TAB indentation, unclosed quote, `---`, a key twice in a block, `: ` in a plain text, a line without `: `, anchors, aliases, tags, `|` `>` texts, `{ }` maps, lists inside one line lists, text after a closing quote or `]`, wrong indentation. Case: `yaml-tab`, `yaml-quote-open`, `yaml-documents`, `yaml-duplicate-key`, `yaml-colon-in-text`, `yaml-no-colon`, `yaml-anchor`, `yaml-flow-map`, `yaml-list-unclosed`, `yaml-nested-flow`, `yaml-indent-after-value`, `yaml-mixed`.
22. Limits: 4 MB per file, depth 24, 100000 nodes. Case: `yaml-limits`, `yaml-deep`.

### files

23. An index (`files:` list): names of letters, digits, `_`, `-` (1 to 60) ending `.yml`, never `index.yml`, duplicates once (case blind), at most 400. Case: `index-names`.
24. A name in `usergames/index.yml` without its file is reported; a `.yml` in `usergames/` the index does not list is not read (log only). Case: `user-files-merge`.
25. `usergames/index.yml` at most 256 KB, each game file at most 4 MB. (no case: covered by the size limit of rule 22)

### merge

26. Plain fields replace: title, keywords, lan-ports, folders, masters, join args, family, protocols, template, icon, steam, priority, probe, query-ports, strict, match, names, modes, versions, builds, launchers, download, fetch, config, redist, heading-style. Case: `merge-replace-fields`.
27. `keywords+`, `lan-ports+`, `folders+` add without duplicates (keywords case blind). Case: `merge-plus-fields`.
28. `masters: KIND+:` appends after a comma when the game already uses that kind, else it replaces. Case: `merge-source-append-same-kind`, `check-masters-append`.
29. `versions+`, `builds+` add lines; a line the table has gets the new value. Case: `merge-versions-plus`.
30. A user file changes a game of the shipped files without a title. Case: `check-change-known-game`.

### keys

31. A key is a readable word; a new key matches `^[a-z0-9][a-z0-9_]{0,15}$` and is no old key. Case: `keys-valid-new`.
32. Old keys are read as today's keys everywhere (game files, user master slots `game:KEY` and `gamekey:KEY`, saved profiles); a key with `:` first becomes lower case with `_`. Case: `keys-renamed`, `keys-rename-table`, `check-old-key`.

### rules

33. A rule is a map of fact to pattern; it matches when every field matches. A list of rules matches when any does. Case: `rules-match`.
34. A pattern matches the whole value (`^(?:P)$`), case blind, culture invariant, within 50 ms; a broken pattern never matches. Case: `rules-match`.
 note (build): Dart RegExp has no time limit; patterns come only from shipped and user files, facts are cleaned and cut to 500.
35. Fields ending `Min`/`Max` compare numbers (invariant decimal) with the fact named without the ending; a fact that is no number fails. Case: `rules-match`.
36. A missing fact fails the rule; an empty rule matches. Case: `rules-match`.
37. `modeFrom: FACT` is no condition: a matching rule says the server's mode is that fact. Case: `rules-mode-from`.
38. `names:` is a list of `when:` rule + `name:` template; the first match gives the name; `$1`.. are the groups of the first pattern that matched, `{fact}` the fact. Case: `rules-names`.

### identify

39. The game of an answer: of all games whose `match` fits the facts, the highest priority; equal priority: the first in catalog order; none: no game. Case: `identify-by-rules`.
40. Every rule of the shipped priority 100+ games leads back to its own game. Case: `identify-table`.

### list-filter

41. An answer stays in a game's list only when all hold (case `list-filter`):
 - Source game (family goldsrc, source `valve:appid=`): no GoldSrc protocol 40 to 48.
 - AppID game: the answer's AppID is the game's; AppID 0 or a Source SDK Base app (215, 218, 243750) only when the game names folders (old Source builds: Counter-Strike: Source v34 says 215; measured 2026-12-02: 29 v34 servers of gs4u were dropped); the Steam list of an appid source (03 rule 10) counts them the same. Hand `valve-goldsrc-list`.
 - strict game: the rules give the answer to this very game.
 - GameSpy name (a game with a gs1 or gsm source): an answer whose gamename is another catalog game's GameSpy name and none of this game's is left out (a master that mixes games; measured 2026-12-01: gs4u sends the UT99 list for `unreal`). Hand `old-masters`.
 - q3 and d3 families: a server a rule gives to a game of the family belongs to that game only; one no rule knows belongs to quake3 (d3: doom3) or to a game without rules.
 - 41a. In addition (it only adds, never takes a server from quake3, from a game without rules or from a game whose rule matches): a q3 answer no rule of any game knows, whose `protocol` is asked by the list sources of exactly one q3 game, belongs to that game too; two games asking the protocol (on any master): nothing is guessed (a `dp` entry `host/port/N` claims N, one `host/port/NAME N` claims N for answers whose gamename is NAME, kind `dpmaster` claims 68, 71, 43, 67, 66 for quake3). Measured that day: the own masters listed servers of new builds that no rule knew and the list dropped them (Soldier of Fortune 2 SoF2Plus 57 of 92, Jedi Academy OpenJK, TaystJK and others 64 of 225, Elite Force ioST:V 11 of 29, RtCW RtcwPro 9 of 70, Jedi Knight 2 1). (tests `list_filter_protocol_test`, `q3_cross_identify_test`: the recorded answers of every Quake 3 family game against every other game's list)
 - folders (when named): the answer's folder starts with one of them, case blind.
 - protocol range; protocol 0 always passes. Sven Co-op 5 (Steam app 225840, Source style answer, protocol 17) is the game `svencoop` (its rule: app 225840, priority 30); the old Sven Co-op mod (protocol 47, 48 and older) stays a mod of Half-Life. Measured 2026-12-02: 11 of 11 Sven Co-op 5 servers of gs4u were dropped by Half-Life (Steam). Legacy CS:GO servers answer with app 4465480 (the game `counterstrike_go` lists that app; measured 2026-12-02: 149 such servers on gs4u under 730, all dropped before, now 181 shown). A source of several parts names its app in the first part (`valve:appid=225840;valve:gamedir=svencoop`). Hand `valve-goldsrc-list`.

### versions

42. Half-Life version text per protocol: `VERSION (Pn)` from the `versions` table of halflife_steam; a protocol not in it: the newest build of `builds` with that protocol; none: `Pn`. Case: `goldsrc-versions`.
 Done (data): wolfenstein_et has its own `modes` table (2 Objective, 3 Stopwatch, 4 Campaign, 5 Last Man Standing, 6 Map Voting); the old data showed the Quake 3 names. Case: `et-modes`.

### sections

43. Data sections (join-templates, rcon, addons, icons, launchers) of all files merge key by key, the later file wins; under `lists` the parameter lists append and the same `name` replaces. Case: `sections-merge`.
44. In data sections an unquoted whole number (up to 9 digits) is a number, `true`/`false` a boolean, all else text. (no case: shown through the users of the sections, 07-join-launch and 12-rcon)

### user-games

45. "New game" writes one block under `games:` of `games_user.yml` (or replaces that game's block); every other line stays. Case: `emit-user-game`.
46. Removing a user game removes only its block. (no case: the same block writer as rule 45)
46a. (08 G56, 2026-12-02) Add a game writes the game's join template the same way: one block `own_KEY` under `join-templates:` `games:` of `games_user.yml` (both made when missing, or that block replaced); removing the game removes that block too; every other line stays. (test core `emit_template_test`)
47. The program writes a readable copy of the shipped files into `games/` of the data folder (never read back) and the `usergames/` templates once. (no case: file copy)

### comments

48. The format of a kind of data file is explained once, where a user finds it: the game files in the header of `data/games/index.yml`, the client files in `data/gamedownloader/README.txt` (08 G24c), the runtimes at the top of `data/redist/redist.yml`. Any other comment says what its line cannot: why a value is surprising, a trap, a unit; short, present tense, without a date, a probe result or who added it (such notes: `docs/reference/DATA-ORIGINS.md`). No line that only names the key, no section banner, no commented out data. A shipped data file holds comments on at most a quarter of its filled lines (6 lines are always allowed; `index.yml` is the reference and not counted). The `usergames/` templates are live files: `index.yml` lists nothing, `example_quake.yml` is a complete own game (`my_quake` with its join template and one launch parameter) that loads when the index lists it. (core test `data_comments_test`)

## Limits

- YAML 4 MB, depth 24, 100000 nodes; index 400 files; user index 256 KB; usergames scan 500 files.
- config 4, redist 6, query-ports 4, lan-port range span under 2000, new key 16 characters.
- Rule pattern 50 ms; pattern cache 500 (cleared when full).

## Data

- Shipped: `data/games/index.yml` (format and every field explained in its header), one `KEY.yml` per game, sections `_masters.yml`, `_join-templates.yml`, `_launchers.yml`, `_rcon.yml`, `_addons.yml`, `_icons.yml`.
- User: data folder `usergames/index.yml` + listed files, `games_user.yml` (written by the program, may be edited).
- Families in the shipped catalog: goldsrc 59, gs1 29, q3 21, gs3 20, d3 5, nwn 3, ase 2, one each of cube, mc, mcpe, odamex, openttd, q2, qw, tribes, tribes2, ts3, zandronum (`catalog-summary`).

## Edge cases

- The old key of a shipped game in a user file changes the shipped game (rule 32).
- A shipped file that does not load leaves fewer games: logged and shown.
- Rule overlaps: priority decides, equal priority falls to catalog order, so the order of `index.yml` matters.

## Acceptance

Golden data: `tests/golden/01-game-catalog/`. Every case passes; `catalog-effective/catalog.json` is the reference for every field of every shipped game.
