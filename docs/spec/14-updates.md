# updates

## Purpose
The program updates itself: a signed list names the new version, the file is checked before it replaces the running program, the new version must confirm its start or the old one comes back, What's New shows once.

## Behaviour

### list
- U1 Source: `update.url` when it starts with `https://` and is longer than 8 characters, else the release list on GitHub; neither: no update look. Never `backend.url`. (case `source-update-url`, `source-update-url-http`, `source-release-list`)
- U2 Envelope: `{"payload": base64 of the payload bytes, "sig": base64 signature}`. Signature: ECDSA P-256 over SHA-256 of the payload bytes, IEEE P1363 form (r and s, 32 bytes each). Public key: base64 SubjectPublicKeyInfo, the release key in the program. (case `read-newer`, `read-other-key`, `release-key`)
- U3 Order of checks: text at most 64 KiB, outer JSON depth 4, signature, payload JSON depth 6, `schema` = 1, replay, version, system, entry. Nothing of a list that fails is used. (case `read-too-big`, `read-changed-payload`, `read-schema-2`, `read-schema-missing`)
- U4 `published` (`yyyy-MM-dd`): older than `update.published` is a replay and refused; the same date passes; a newer date is stored. (case `read-replay`, `read-published-same`)
- U5 fix: a list without `published`, or with another form, skips the replay check; the release tool always writes it, so refuse such a list. (case `read-no-published`, `read-bad-published`, `published-required`)
- U6 `version` must be `N.N.N` (1 to 3, 1 to 3, 1 to 5 digits) and newer than the running version; otherwise nothing is offered (no error). (case `read-same-version`, `read-older-list`, `read-bad-version`, `read-version-digits`)
- U7 `files.RID`: RID `win-x64` or `linux-x64`, x64 only; another system (macOS, ARM, x86) gets nothing. (case `read-linux`, `read-rid-missing`, `read-rid-unknown`)
- U8 Entry: `url` https, `size` 1 to 400 MiB, `sha256` 64 hex digits (any case, used lower case); else the list is refused ("broken entry"). (case `read-http-url`, `read-size-zero`, `read-size-max`, `read-size-over`, `read-sha-short`, `read-sha-upper`)
- U9 Allowed file hosts: https, no user part, and the host (any port, any case) is the host of the list source, `github.com`, `objects.githubusercontent.com` or `release-assets.githubusercontent.com`; another host refuses the list, even signed. (case `host-allowed`, `read-host-foreign`, `read-host-userinfo`, `read-host-backend`, `read-host-github-assets`)
- U10 Optional `notes`: `[{"version", "text"}]` (whats-new). A list without notes is still read. (case `notes-none`)

### check
- U11 GET without automatic redirects: at most 5 hops, every hop to an allowed host (U9), else "The update redirects to a host reHLSW does not load from." (case `redirects`)
- U12 404 = no update; another non 2xx = error; a Content-Length over 64 KiB or a body over 64 KiB = "The update list is too big." (case `check-answers`)
- U13 Hosts use normal certificate checks; only a list source on the backend host itself (`update.url`) goes through the backend client (pin, 15). (case `check-answers`)
- U14 fix: a list from another host may take 20 minutes (the download timeout); the list look has 20 s on every host. (case `check-answers`)
- U15 After a good look `update.lastCheck` = now (UTC, round trip form); a newer `published` is stored. (case `check-answers`)

### download
- U16 Target `<program>.new`, deleted first. Content-Length, when sent, must equal `size`; more bytes than `size` stop the download; fewer = "The download is incomplete."; SHA-256 is computed while writing (what is checked is what was written). (case `download-checks`)
- U17 Wrong SHA-256: the file is deleted, "The checksum does not match. Nothing was changed." (case `download-checks`)
- U18 Linux: the new file gets the file mode of the running program. Progress is reported as a fraction of `size`. (case `download-checks`)

### swap
- U19 The program can replace itself only when it is a published program file (not run through `dotnet`), the file exists and its folder is writable (probe `<program>.w<pid>`); else "reHLSW cannot replace its own file here. Download it from the release page." (case `swap-steps`)
- U19a: a folder program (the Flutter build: its code is `data/app.so`, on Linux `lib/libapp.so`, next to the engine library) cannot replace itself by swapping the one program file: measured on a real package, a release zip as the file left `rehlsw.exe` a zip that does not start, a runner as the file changed nothing (app.so kept). Until a package format is decided: no automatic look; Check for updates says "reHLSW V is available. reHLSW cannot update its program folder itself yet. Download it from the release page." and offers no Update now; `install` refuses with that line before any download. (case: platform_test U19a, app services_test U19a)
- U19b: an installed copy (the installer's `unins000.exe` beside the program) can update: by the new installer (U22b). A folder program without it (the zip) keeps U19a. (test `platform_test`)
- U20 Swap: delete `<program>.old`; move the program to `.old` (Windows allows renaming a running program); move `.new` to the program name; if that fails, `.old` comes back. Each move is tried up to 20 times, 500 ms apart, on in-use and access errors (virus scanners hold fresh files). (case `swap-steps`)
- U21 Messages: "The program file could not be moved aside." / "The new program file could not take its place. The old one is back." (case `swap-steps`)
- U22a: one install at a time: a second Update now while one runs gets "Update failed: An update is being installed already." and no second offer shows while it runs (two installs wrote one `.new` and the second swap put the new file into `.old`, the way back). An error of the install (a start that fails) shows as "Update failed: REASON". (case: platform_test U22a, app update_offer_test)
- U22b: Update now of an installed copy: the list's file must be an installer (`...setup.exe`, else "Update failed: The update is not an installer. Download it from the release page."; an installer offered to another kind of program is refused the same way as U19a); it is loaded to `<program>.setup.exe` with the checks of U16 and U17, guard Begin, then it is started with `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1` and this process ends. The installer replaces the whole program folder and starts the program with `--restart`. `<program>.setup.exe` goes at the next start (U32). No `.old`: a new version that fails its start is marked bad, nothing is rolled back. (test `platform_test`)
- U22 After a good swap: guard Begin (from, to, the signed list), start the program with `--restart` (it waits up to 10 s for the instance lock), end this process. (case `guard-confirmed`)

### guard
- U23 State file `update-state.txt` in the data folder: lines `phase=`, `from=`, `to=`, `exe=` (absolute program path), `tries=` (0..99); phase pending, trying, notes, back; written atomically (temp file, then move). Over 4096 bytes, unknown phase, a version not `N.N.N` or a relative path: no state. (case `guard-state-garbage`, `guard-state-bad-phase`, `guard-state-relative-exe`, `guard-state-bad-version`, `guard-state-huge`)
- U24 Begin(from, to, list): both `N.N.N`, program path without control characters, else nothing is written; the list (at most 64 KiB) goes to `update-list.json`, a longer or empty one deletes it; phase pending, tries 0. (case `guard-confirmed`, `guard-bad-begin`)
- U25 At start, after the instance lock and before any window: a state of another program path is ignored and kept. pending with to = this version: trying, tries + 1. trying with to = this version: roll back and start the old program. notes with to = this version: What's New. back with from = this version: mark to as bad, clear, tell the user. Any other state: cleared. (case `guard-confirmed`, `guard-no-confirm`, `guard-other-version`, `guard-other-exe`)
- U25a: What's New is a dialog "What's New" (420 wide): "reHLSW was updated.", "reHLSW VERSION", the notes of each version (version bold, its lines, a blank line between; none: "No notes for this version."), Close; the Servers window shows it once after the start, never in check runs. (test `whats_new_test`)
- U26 Confirm 10 s after the windows are up: trying becomes notes and `.old` is deleted; What's New. A second Confirm does nothing. (case `guard-confirmed`)
- U27 A clean end before the confirmation sets trying back to pending while tries < 3: at most 3 tries in all. (case `guard-interrupted`)
- U28 A terminating crash while trying rolls back at once (the crash report is written first, the instance lock is released) and starts the old program. A crash after the confirmation does nothing. (case `guard-crash`, `guard-crash-after-confirm`)
- U28a: in the program the crash of U28 is an error out of the start itself: while a new version is on trial (before its confirmation), the report is written (15 B81a), then the old program comes back at once and this one ends. An uncaught error the program lives through (a stray async error after the start) writes its report only, as the old app rolled back on a terminating exception only; a process that dies rolls back at its next start (U25). (no case: `app/test/qa_crash_report_test.dart`, `app/test/qa_review_crash_scrub_test.dart`)
- U29 Roll back: needs a non empty `.old`, else the state is cleared (no loop). The running file moves to `.bad`, `.old` takes its name; a failed move puts the files back and clears the state. Done: phase back. Only trying rolls back, and trying is never written again for this update. (case `guard-no-confirm`, `guard-no-old-file`)
- U30 The old version after a roll back: dialog "The new version did not start. The old one is back." / "It is not offered again automatically." / "reHLSW VERSION", Close. (case `guard-no-confirm`)
- U31 `update-bad.txt`: versions that did not start, newest first, at most 10 valid lines, file at most 4096 bytes. A bad version is offered only when the user looks himself, with the line "This version did not start last time." (case `guard-no-confirm`, `guard-bad-versions`)
- U32 While pending or trying `.old` stays. Clean up at start (in the background, the old process may still hold its file): delete `.old` (kept while trying), `.new`, `.bad`; 3 tries, 300 ms apart. (case `guard-confirmed`)

### whats-new
- U33 Once in phase notes: the list of `update-list.json` (at most 64 KiB) is checked again (signature, schema) and the notes of every version after FROM up to this version are shown, newest first; then the state is cleared. 2 s after the start, or right after the confirmation. (case `guard-confirmed`, `notes-range`, `notes-other-key`)
- U33a: the notes of U33 go to the What's New window through one hook (version, notes); while no window takes them they wait, at most one set, and show when the window comes. (no case: `app/test/qa_crash_report_test.dart`)
- U34 Notes: entries of the wrong shape are skipped; versions must be `N.N.N`; one note per version (the first wins); at most 30 entries are looked at; 1500 characters per version, 6000 in all, 40 lines per version. (case `notes-range`, `notes-shapes`, `notes-length`, `notes-total`, `notes-lines`)
- U35 Plain text: control, format, surrogate, private use, unassigned, line and paragraph separator characters dropped (emoji too); tab to space; CR LF and CR to LF; trimmed; an empty note is skipped. (case `notes-plain`, `notes-shapes`)
- U36 A list without notes: the window shows the version without notes. (case `notes-none`)

### flow
- U37 Automatic look 20 s after the start, only when `update.auto` is not 0, the last look is 20 h or more ago, no game runs and the program can replace itself. One look at a time. (case `flow`)
- U37a fix: a last look after the current time (the clock was set back, or ran ahead once) counts as no look: the automatic look happens; before, no automatic look came until the clock passed that time (a run in 2038 stopped them for years). (no case: `packages/rehlsw_platform/test/qa_clock_jump_test.dart`, `clock_skew_test`)
- U38 Settings > Interface "Check for updates": always looks; says "reHLSW VERSION is up to date."; while no source is set (U1) it makes no network call and says "No update source is set." (U38b) or "Could not look for updates: REASON". (case `flow`)
- U38b: Check for updates with no update source (U1) says "No update source is set."; it is never "up to date" when nothing was looked at. The automatic look stays silent. (tests platform `app_flow_test`, app `services_test`)
- U38a A failed look or update shows the program's own sentence ("The checksum does not match. Nothing was changed.", "The update server answered N.") and for any other error (no connection, a refused certificate, a timeout, a file the system refused) a plain one: "Could not look for updates: The update server could not be reached." and "Update failed: The update could not be completed."; never `SocketException: ...` or `FileSystemException: ...`. The error's text goes to errors.log as `Update error: TEXT`. Before, the exception's text stood in the line. (tests `app_flow_test`, app `update_offer_test`, `backend_texts_test`)
- U39 Offer dialog "Update": "reHLSW V is available." / "You have X. The download is SIZE, checked before it is used.", buttons "Update now" and "Later"; while working "Downloading NN%", "Installing ..."; failure "Update failed: REASON". (case `flow`)
- U40 (dropped 2026-12-04 with the usage statistics, 15 B70) Telemetry codes: available, ok (swapped), failed_download, failed_checksum, failed_signature, failed_swap, started, rolled_back. (case `flow`)
- U41 fix: size and length errors of the download are counted as failed_signature (they are list format errors in the old code); count them as failed_download. (case `flow`)

### release
- U42 Release tool: `manifest VERSION BASEURL OUTDIR win-x64=FILE [linux-x64=FILE] [notes=FILE]`; BASEURL https; private key only from the environment (`REHLSW_UPDATE_KEY`, PEM); `url` = BASEURL + "/" + escaped file name; `published` = UTC date; payload at most 48 KiB. Notes file: `## N.N.N` starts a version, other `#` lines are comments, at most 20 versions, 1500 characters and 40 lines each. It also writes `OUTDIR/releases.txt`: the versions already there, VERSION and the notes versions, one `N.N.N` per line in version order (the intake's list, 15 B66). (case `release-tool`; releases.txt: `test/release_versions_test.dart`)
- U43 The private release key is never in a repository; the program holds the public key only. (case `release-key`)

### release host
- U50 Windows installer `rehlsw-VERSION-setup.exe` (`tools/app/installer.iss`, Inno Setup, built by `tools/app/pack.ps1` when ISCC is found): per user, no admin rights, into `%LOCALAPPDATA%\Programs\reHLSW`; the packed program folder without `data\user`; Start menu entry, optional desktop entry; uninstall leaves the profile. `/RELAUNCH=1` starts the program with `--restart` after a silent run. The update list of a release names this file for `win-x64`; the zip stays the portable download (U19a).
- U51 Release workflow `.github/workflows/release.yml`: on a tag `vN.N.N` equal to the program's version: check, pack (zip and installer), sign the list with `REHLSW_UPDATE_KEY` (U42, U43), publish zip, installer, pdb and `update.json` as the GitHub release. Code signing of program and installer is a step of its own, off until a certificate exists.
- U44 List and files are assets of a GitHub release: `update.json` of U42 and the program files, BASEURL `https://github.com/OWNER/REPO/releases/download/vVERSION`. Same envelope, key and checks (U2 to U18); GitHub's redirects to its asset hosts pass U9 and U11. (case `source-release-list`, `redirects`)
- U45 Our server serves no update route: `GET /v1/update` and `/v1/update/files/NAME` are 404 `not_found` (15 B8). (case `live-update` in 15, `live-update-file-update-json` in 15, `live-update-file-hidden` in 15, `live-update-file-backend-pfx` in 15, `live-update-file-no-such-file-zip` in 15)

### package
- U46 The Windows package is the Release folder of the build: `rehlsw.exe`, `flutter_windows.dll`, `data/` (`app.so`, `icudtl.dat`, `flutter_assets`, `shipped`). It needs nothing beyond Windows 10 or 11 x64: the C runtime is linked in, every imported DLL is in the folder or part of Windows. (check `tools/app/package_check.py`)
- U47 No build path in a shipped file: the program names its PDB without the folder; only the PDB holds build paths. No profile, test data, keys, logs or `.old` files ship. (check `tools/app/package_check.py`)
- U48 One version: `appVersion` (`app/lib/core/version.dart`) = the pubspec version = the program's file version. (check `tools/app/package_check.py`)
- U49 Pack: `tools/app/pack.ps1` makes `dist/release/reHLSW` (the Release folder without the pdb and without `data/user`, plus `README.txt`, `LICENSE.txt`, `LICENSES/` including `LICENSES/THIRD-PARTY-NOTICES.md`), zips it as `dist/release/rehlsw-VERSION-win-x64.zip` (forward slash names) and keeps the pdb beside it as `rehlsw-VERSION-win-x64.pdb`; last step `package_check.py --pack`. The engine owns `data` next to the program; a writable unpacked folder keeps the profile in `data/user` (S36a in 13). (check `tools/app/package_check.py --pack`)

## Limits
- List 64 KiB (release tool 48 KiB payload), JSON depth 4 outside and 6 inside, file 400 MiB, 5 redirects.
- Notes: 30 entries, 1500 characters and 40 lines each, 6000 in all.
- State file 4096 bytes, bad list 10 versions and 4096 bytes, 3 tries, confirm after 10 s.
- Look 20 s after start, then not before 20 h; moves 20 tries x 500 ms; clean up 3 x 300 ms.

## Data
- Payload: `{"schema":1,"version":"0.3.0","published":"2026-11-20","files":{"win-x64":{"url":"https://...","size":N,"sha256":"64 hex"},"linux-x64":{...}},"notes":[{"version":"0.3.0","text":"..."}]}`.
- Files next to the program: `.new` (download), `.old` (way back), `.bad` (rolled back file). Data folder: `update-state.txt`, `update-list.json`, `update-bad.txt`.

## Edge cases
- Program in a read-only folder: no automatic look; a manual look offers the release page.
- A virus scanner holding the fresh file: moves are retried (U20).
- Two copies of the program share a data folder: the state is bound to the program path (U25).
- A replaced program file (by hand) with an old state: the state is cleared (U25).
- A downgrade is never offered (U6); a replayed old signed list is refused (U4).
- The new version closed at once by the user: counted as a try, at most 3 (U27).

## Acceptance
Golden data: `tests/golden/14-updates/`.
