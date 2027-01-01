# Privacy Policy

reHLSW has no accounts, no telemetry, no analytics, and no crash uploads.

IP-to-country lookups run offline using the bundled GeoIP database (`data/geo/geoip.rgeo.gz`) with no external requests.

When reHLSW contacts a remote server, that server receives your IP address and standard protocol or HTTP request metadata (such as requested path and user agent). Because `master.rehlsw.workers.dev` and `lite.rehlsw.workers.dev` are hosted on Cloudflare Workers, Cloudflare also sees the request IP address and standard HTTP request metadata needed to serve the request.

## Automatic requests

Each automatic request below can be turned off in Settings:

- Built-in Steam server feed (`master.rehlsw.workers.dev`): read-only HTTPS GET requests for static Steam server snapshots (and classic-game snapshots for reHLSW Web). Official desktop releases include built-in feed authentication (app version, key ID, timestamp, and request signature, with no user identifier). Self-builds without feed credentials leave the built-in feed disabled. To browse Steam server lists in a self-build, add a Steam Web API key (for direct Valve queries) or a custom HTTPS feed URL in `Settings > Master Servers > Steam` (direct community master servers and LAN scans still work). Uncheck `Use built-in Steam server feed` in `Settings > Master Servers > Steam` to disable it, or set a custom HTTPS feed URL. The hosted Steam feed backend code is maintained separately, and the desktop app works without it.
- Shared fake-server blocklist (`master.rehlsw.workers.dev`): read-only HTTPS GET requests for the shared fake-server blocklist (official desktop releases only, disabled on self-builds without feed credentials). Uncheck `Use shared fake-server blocklist` in `Settings > Master Servers > Steam` to disable it.
- Signed app update check (`github.com`, `release-assets.githubusercontent.com`, and `objects.githubusercontent.com`, or a configured custom update URL): checks for a newer signed `update.json` release manifest once after startup (~20 s, deferred while a game runs, with up to 3 retries on network failure) using conditional HTTP (`ETag` / `304 Not Modified`) and every 24 hours while open. Can be disabled in Settings, and is automatically disabled on package-managed installs (APT, DNF, Flatpak, and Microsoft Store).
- Installed game client update check (`github.com`, `api.github.com`, and configured client release hosts): checks installed open-source clients for newer versions 30 seconds after start and every 24 hours thereafter. Can be disabled in Settings (`Check for updates automatically`), and is automatically disabled on package-managed installs (APT, DNF, Flatpak, and Microsoft Store).

## User-initiated requests

The following network traffic runs only when triggered by the user:

- Direct UDP and TCP game server queries, ping, traceroute, RCON, LAN discovery, and game master servers (see `data/games/_masters.yml` and per-game definitions in `data/games/`).
- Community HTTPS server list APIs:
  - `raw.githubusercontent.com` (Xash3D FWGS server list)
  - `plutonium.pw` (Plutonium)
  - `master.333networks.com` (333networks)
  - `master.openra.net` (OpenRA)
  - `master1.ddnet.org` (DDNet / Teeworlds)
  - `api.open.mp` (SA-MP / open.mp)
  - `api.soldat.pl` (Soldat)
  - `master.quakeone.com` (QuakeOne)
  - `swat4stats.com` (SWAT 4)
  - `api.bflist.io` (Battlefield series)
  - `master.iw4x.io` (IW4x)
  - `api.wardogservers.com` and `wardogserverlist.com` (WARDOGS)
  - `gsh.w3dhub.com` (W3D Hub)
  - `crymp.org` (CryMP)
  - `master.mtasa.com` (MTA:SA)
  - `api.nwn.beamdog.net` (Neverwinter Nights: Enhanced Edition)
  - `master.tribesnext.com` (Tribes 2 / TribesNext)
  - `hub.spacestation14.com` (Space Station 14)
  - `servers.luanti.org` (Luanti)
  - `servers.openrct2.io` (OpenRCT2)
- Optional Steam Web API (`api.steampowered.com`): contacted only if you enter your own Steam Web API key in `Settings > Master Servers > Steam`.
- Game client archive and runtime downloads: SHA-256-pinned game archive downloads (and rolling GitHub release builds verified against GitHub Releases API SHA-256 digests) from official project hosts shown before download, plus the optional Microsoft-signed DirectX 9 runtime (`download.microsoft.com`, only after explicit confirmation).
- Optional local router UPnP port mapping: used only on the local network when enabled for live RCON server logs.

## Optional Steam Web API key

Entering a Steam Web API key is strictly optional. If you configure one:

- Transmission: sent only over HTTPS to `api.steampowered.com/IGameServersService/GetServerList/v1/` with redirects disabled, never to `master.rehlsw.workers.dev` or any third party.
- Storage: on Windows, protected with per-user Windows DPAPI (`CryptProtectData` with app-specific entropy). On Linux, stored in a `0600` owner-only file with local machine-id obfuscation (not an OS keyring). Checking `Session only` keeps the key in memory only and never writes it to disk.
- Scope and revocation: a Steam Web API key cannot log into your account, change your password or email, bypass Steam Guard, use your Steam Wallet or Community Market, or accept, confirm, or cancel trades. If a key leaks, it has write access to `IGameServersService` (Game Server Login Tokens on your account), read access to trade offers and profile data per your privacy settings, and shares your 100,000 calls/day quota. Never share your key, and revoke it in one click at `https://steamcommunity.com/dev/apikey`.

## reHLSW Web

[reHLSW Web](https://lite.rehlsw.workers.dev) is the read-only browser edition hosted on Cloudflare Workers:

- Fetches Steam and classic-game snapshots over a same-origin `/api/v1/*` proxy on `lite.rehlsw.workers.dev` (forwarded internally to `master.rehlsw.workers.dev`), and fetches WARDOGS lists from `api.wardogservers.com` (with join links via `wardogserverlist.com`).
- Sets one strictly necessary first-party session cookie (`__Host-rehlsw_sess`, `HttpOnly`, `Secure`, `SameSite=Strict`, 30-minute lifetime, non-tracking) to authenticate same-origin `/api/v1/*` proxy requests.
- Stores UI preferences (skin, theme, filters, and favorites) locally in your browser's `localStorage`.
- Never asks for, transmits, or stores Steam Web API keys or RCON passwords.
- Uses no third-party analytics, ads, or tracking cookies. As with any website, Cloudflare Workers and the queried API hosts see your request IP address and standard HTTP headers.

## Local storage (desktop)

Settings, favorites, server caches, and optional credentials are stored locally on your machine. On Windows, saved Steam Web API keys and RCON passwords are protected with per-user Windows DPAPI (`CryptProtectData`). On Linux, saved keys are stored in a `0600` owner-only file. Session-only mode keeps the Steam Web API key in memory only.

## Third-party privacy policies

External services that receive requests from reHLSW are governed by their own privacy policies:

- Cloudflare (`master.rehlsw.workers.dev` and `lite.rehlsw.workers.dev`): [Cloudflare Privacy Policy](https://www.cloudflare.com/privacypolicy/)
- GitHub (release update checks, releases, and client downloads): [GitHub General Privacy Statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)
- Valve (optional Steam Web API): [Steam Privacy Policy Agreement](https://store.steampowered.com/privacy_agreement/)

## Contact

Questions or privacy reports: `rehlsw@proton.me`

See also [SECURITY.md](SECURITY.md) for vulnerability reporting and release verification.
