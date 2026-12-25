Client files (gamedownloader)

One .yml file per game: the free clients reHLSW can install for it. Shipped files are read-only and cannot be
overridden by same-name files in the data folder. Users can add custom games as own-<key>.yml in
%APPDATA%\reHLSW\gamedownloader on Windows, ~/.config/rehlsw/gamedownloader on Linux, or data/user/gamedownloader for portable installs (with own-file restrictions and mandatory literal SHA-256).
Format: the YAML subset of the game files (games/index.yml). One client per file, or several under "clients:".

FILE (a client may repeat any of these, its value wins)
  game        keys of the game files (games/) this file serves, comma separated
  clients     list of clients (without it the file is one client)
  extras      items shown for every client of the file, while an item for one client goes in its "items"
  notes       up to 3 lines under the list (notes-windows / notes-linux override per OS), links: [text](https://...) or [text](folder)
  heading-style  caps-colon (INSTALL TO:, default), caps, plain, plain-colon (group headings never get a colon)

CLIENT
  name        shown name
  order       position in the list, 0 first
  default     yes = preselected (else the first)
  servers     yes = joins the servers of the game lists
  options     launch options of the client, set at the install
  title       name of the row under Available Games (default: the game name)
  available   no = the game is not free: listed under Available Games without a note
  steam       Steam app number: the client is the game on Steam, Install opens Steam (no items)
  open-folder yes = button "Open install folder", the folder may hold files already
  about       one short line under the name (about-windows / about-linux override per OS)
  info        replaces the version line (12.3.0, released ...) (info-windows / info-linux override per OS)
  exe         program that starts the game, may lie up to 3 folders down (bin64/sauerbraten.exe)
  exe-linux   the same on Linux (no .exe). A client without a Linux build is not offered there
  start-in    install = starts in the install folder, not in the folder of the program
  connect     join arguments. <ADDRPORT> and <PASSWORD> are replaced (no password: the token goes, with a +cvar before it)
  launch      launch options added when an item with "as" is installed
  iwads       base game files by priority, the first found becomes -iwad
  preset-file, preset-fallback-file, preset-fallback-unless, preset, preset-prefix
              start settings written once after the install. preset-prefix seta quotes every value
  preset-file-linux  another preset-file path on Linux
  game-data   optional copy-from-existing-folder spec (label, games, require-all, require-any, copy, skip, subdirs, into, into-linux)
  items       downloads. Exactly one has required: yes (the client), the others are rows of this client only

ITEM
  name        shown name
  url         https download from an immutable tagged GitHub release or an allowed direct host
  url-linux   the Linux build of a program (with sha256-linux, copy-linux, as-linux, strip-linux, into-linux, only-linux, eula-linux, eula-name-linux ...).
              An item with only url is a Windows program or data for every system
  sha256      literal 64-hex SHA-256 checksum, required for every download (rolling tags and /releases/latest/download/ are rejected)
  fallback-url         optional backup https download used automatically if url is unavailable (HTTP 404/410/5xx, missing asset, or network/timeout error),
                       with the same HTTPS, host, archive format, and literal SHA-256 rules as url (never used on cancel, checksum mismatch, or disk error)
  fallback-sha256      literal 64-hex SHA-256 checksum for fallback-url (required when fallback-url is set)
  fallback-url-linux   optional Linux backup https download for url-linux (paired with fallback-sha256-linux)
  page        link behind the name
  required    yes = the client itself
  default     yes = ticked at the start
  group       heading in the list
  only        take only these paths of the archive
  flatten     yes = files go into the folder itself
  copy        yes = keep the file as it is
  as          file name used by copy
  manual      yes = no download, the row opens its page (manual-windows / manual-linux for one OS)
  libs        yes = allow .dll/.so shared libraries from a shipped extra archive (never .exe or scripts, libs-linux for Linux)
  tickbox     no = no tickbox (link rows have none unless yes)
  eula        page with the license of the maker: a window shows it before the download ("I Agree" / "I Disagree")
  eula-name   heading of the license window
  eula-start, eula-end   text where the license begins and ends on the page (default: the whole page text)
  strip       number of leading folders of the archive that are dropped (1: quake3-latest-pk3s/baseq3/x -> baseq3/x)
  into        folder of the install folder the files go into (ioquake3/)
  inner       a zip in the archive unpacked in its place, then dropped (inner-linux)

Downloads come from pinned GitHub releases or the hosts the program allows. Supported archive formats: zip, tar,
tar.gz, tar.bz2, and tar.xz only (.7z, .rar, and .tar.zst are not supported). Game installers are not executed.
