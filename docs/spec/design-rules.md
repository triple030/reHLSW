# Design rules

- Every window uses responsive layout or constraints with min/max sizes.
- Colors and sizes are defined through theme tokens across the 3 active skins (`reHLSW`, `reHLSW Retro`, and `2003`) and 20 built-in color themes.
- Every control defines clear state variants (Rest, Hover, Pressed, Disabled, Focus, Checked, Selected).
- UI texts use American spelling: Color, Colorize.
- Dialog buttons: Apply sits left of Close.
- A click acts at once: pressed state, selection, and the click's action show in the frame of the click without waiting for a possible double click. A double click is a second click on the same control within 500 ms and runs its own action after the first click has acted. Rows with a double click use `Interactive` (`app/lib/ui/widgets/controls.dart`), never a double-tap recognizer beside a tap. Only window title bars (drag, double click, no click action) keep one. Selection or build never reads files, the registry, program files, or the process list. (app tests `click_at_once_test.dart`)
- Shadows: tight, crisp window shadows without wide fog or 8-bit banding (~13 px side, ~18 px bottom: blur 16, dy 5 plus contact shadow and 1 px dark outer ring, dark modes add a light 1 px inner edge). Windows, dialogs, and menus take them from one place (`app/lib/theme/shadows.dart`), clipped outside the window frame so corners stay clean.
- Smooth icons: vector UI icons (16 px and 20 px, caption glyphs, retry badge, check marks) draw with round caps, round joins, and anti-aliasing. Game icons keep their 16 or 32 px slot size and draw with `BoxFit.contain`, medium filter quality, and anti-aliasing so high-DPI and scaled views stay smooth.
- Heading gap: the first text of a dialog stands at least 4 px under its title bar in every skin. (app test `ux_fix_test`)
- Contrast: text the user reads (labels, hints, notes, menu entries) has at least 4.5:1 against its ground (WCAG AA) in `reHLSW` and `reHLSW Retro`, measured for the text, secondary, and muted roles on the content, sidebar, and list grounds. Only disabled text and field placeholders may be dimmer. Classic `2003` keeps its measured inks. (app test `ux_fix_test`, `win_dialog_contrast_test`)
- Menu keys: in an open menu or list the arrows move, Enter picks, Esc closes, a letter or digit goes to the next entry starting with it, Home and End go to the first and last entry, Page Down and Page Up move 15 entries. (test `menu_keys_test`)

## Texts

The wording of everything the user reads: menus, buttons, tooltips, titles, labels, hints, and notices.

- T1 Simple, short, plain: a LAN party visitor understands a text at once. No internals (exception text, key names, file formats). Include a path only where the user needs it. Never expose internal code terms ("entry", "protected store", "server browser", "built", what reHLSW "knows" or "speaks"). Use plain grammar ("is not an installer", never "is no installer"). (test `texts_plain_test`)
- T2 One name for one thing: an action, object, or state uses the same name in every menu, button, tooltip, dialog, and notice of every skin. Two entries with one name open the same thing:
  - `Connect`: joins the chosen server (T3).
  - `Quick refresh` (F6): queries the listed servers again. `Refresh all` (F5): reloads the list and queries every server. A row: `Refresh server`. The keys work in every skin (05 L2f).
  - `Server info`: the window with one server's details (06 S0b). Menus open it with `Server info...`, and the Retro tool and tooltip say `Server info`. `Preview` is the band under the list (06 S0b). `Server info` names nothing but the window.
  - `Game options...`: opens the Options window of a game (title `Options - GAME`). The Games row menu says `Options...` (08 G0).
  - `Add a server...`, `Server sources...`, `Server lists`, `Add a game...`, `Find installed games`, `Settings...`.
  - `Choose executable...`: asks for a game's program file. `Install client...`: opens the install window of a free client.
  - `Players`: people on a server, never `Users`.
- T3 The action that joins a server is `Connect` on every button, menu, and tooltip (`Connect to server` nowhere). Kept where specific: `Join anyway` (07 J16, J7). Sentences may say "join".
- T4 Case: sentence case (first word and proper names capitalized) for menu entries, buttons, check boxes, field labels, hints, notices, and window titles. Proper names keep their spelling: reHLSW, Steam, Rcon, `Server info`, `Game Options`, and Settings tabs. Section headings of classic windows use capitals (`MY GAMES`, `LAUNCH OPTIONS`). Kept in title case: the Games row menu (08 G0: `Install Client...`, `Open File Location`, `Add Desktop Shortcut`), the menu bar of `reHLSW Retro` (13 S100c: `Multi Server Insert...`, `Rcon Section`) with its tooltips (S100j), `Smooth Window Rendering`, `Start Window`, `Change Level` in the classic Rcon band, and `I Agree` / `I Disagree`.
- T5 Punctuation: a label ends with `...` only when a further window or question follows before anything happens (including a file chooser). A label has no period, a sentence has one, and a field label ends with `:` when its field or value follows on the line. Shown shortcuts work and appear once per menu. Never place two separators in a row or at the start or end.
- T6 Numbers: a count of one reads in the singular (`1 server`, `1 game`, `1 minute ago`), with no `(s)` in new texts. Thousands use a comma in counts (`1,800 servers`).
- T7 No double explanation: a dialog states its matter once (title, then question or fields, without repeating the title as a body heading, 13 S100h). A hint under a field says only what its label does not. A tooltip names its control where the control shows no word (kept on `reHLSW Retro` tools, 13 S100j). A notice does not repeat what the window already shows.
- T8 Errors and empty lists: state what happened and what the user can do, with no blame and no internals.
- T9 Leftovers: no text names a feature the program does not have, no entry opens nothing or only repeats its menu name, and no entry stays permanently disabled.
- T10 Translations (13 S61 to S65c): every UI text has an entry in `_template.txt` and in all 28 shipped language files with the same placeholders. Foreign data is never translated. A label shown only with its value uses one placeholder entry (`Location: {path}`), never the label alone. (check `tools/qa/lang_check.py`, test `texts_plain_test`)
- Classic 2003 pinned wordings: tabs `Internet`, `Favorites`, `History`, `Lan`, buttons `Change filters`, `Add a server`, `Sources`, `Lists`, `Rcon`, `Games`, `Quick refresh`, `Refresh all`, `Connect`, filter bar (`Has users playing`, `Is not password protected`, `Server not full`, `Scan only installed games`, `Hide unresponsive`, `Hide fake servers`, `Latency`, `Quick add`), Server info window (`Players on this server:`, `Auto-retry when the server is full`, `Cvars >>`, title `Server info - NAME`), Settings pages (`Interface`, `Master Servers`, `Supported Games`, `Smooth Window Rendering`, `MASTER SERVER LIST`), Games list (`MY GAMES`, `AVAILABLE GAMES`, `Add a game...`), Game Options (`GAME EXECUTABLE`, `GAME CONFIG (JOINING SERVERS)`, `LAUNCH OPTIONS`), and Rcon band (`Change Level`, `Kick all on map change`, `Rcon password`).
- (tests `texts_consistency_test`, `parity_ui_texts_test`, `lang_foreign_test`, `min_width_text_test`)
