# lan

## Purpose
Find game servers on local networks and VPN adapters without flooding the network or trusting incoming packets.

## Behaviour

## Sweep
- Unicast ping sweeps stay bounded to each private local network (at most `/22`, 512 pings at a time, 350 ms each, result cached 30 s).
- Virtual adapters (names containing `br-`, `veth`, `vmware`, `virtualbox`, `vethernet`, `hyper-v`, `docker`, `tailscale`, `zerotier`, `wsl`, `vpn`, `tap-`, `tun`), loopback, tunnel, and PPP interfaces are excluded from sweeps and subnet broadcasts, as are networks where this machine is `.1` (host side of VM/container bridges).
- Hosts that answer a ping or were previously seen (`lan.knownHosts`, `lan.knownServers`) are queried directly in addition to broadcast discovery so servers bound to a single IP (such as HLDS `+ip`) are still discovered.

## LAN server search
Only what is LAN specific. Requests and answers per family are in `02-queries.md` (rules 3, 4, 12, 30, 40, 42, 51), challenge answers in rules 6 and 19, game matching in `01-game-catalog.md` rule 41, and the LAN tab behavior in `05-server-lists.md` (L24, L26).
- N49 Queries of each query family go to every broadcast address (`255.255.255.255` and each private subnet broadcast) on the LAN ports of the game (including Quake 2 27910 to 27915, QuakeWorld 27500 to 27505, and Quake 3 27960 to 27965), spaced 25 ms between ports. The broadcast list is read at most every 10 s. Local networks and masks are read before each search. GameSpy 1 `\basic\` answers without `hostname` supply `gamename` and missing `gamever` for the `\info\` answer from the same sender. Rows appear one by one as servers answer: broadcasts, known hosts, and known servers are queried first while the ping sweep runs and newly discovered hosts are queried after it. A server on this machine is shown under the first local LAN address. (no case: broadcast reaches the real network)
- N49a Default LAN ports are set from live server defaults where a clear default exists (Unreal 7778, Vietcong 15425, Vietcong 2 19967, Painkiller 3455, SWAT 4 10481). Doom and Doom II are discovered through Odamex and Zandronum. (test core `lan_owner_matrix_test`)
- N50 Directly queried targets: hosts on private networks that answer ping (each private network at most `/22`, 512 pings at a time, 350 ms each, kept 30 s), hosts seen with servers before (`lan.knownHosts`, private IPv4, 32, newest last), and servers found before (`lan.knownServers` as `family@ip:port`, 200). (case `known-servers`, `sweep-range`)
- N51 A2S games also probe ports 27000 to 27100 directly only when at most 32 hosts are present. (no case: network)
- N51a Each query of the search is sent twice, the second time 20 port steps (0.5 s) after the first to the same addresses, including known servers. Challenges are answered up to twice per address. (test `app_api_test` LAN search)
- N51b The ping of a LAN row is measured from the last query sent to that address and port (including broadcast for that port) to the answer, stamped on send, and later steps of other families on the same port do not overwrite it. On Windows the sweep pings via the ICMP API (`IcmpSendEcho2` in `iphlpapi`, 32-byte payload, matching sender address and success status, immediate send errors freed at once, unsignaled reply buffers capped at 256 with fallback to `ping`). On Linux and macOS it uses the system `ping` binary. Pings run outside the search isolate so they do not stall answer timestamps. (test `app_api_test` LAN search, `io_network_test` ping)
- N52 A host with a discovered server may be deep-scanned on ports 1024 to 65535 across families at most every 10 minutes per host and at most 8 hosts, pausing every 8000 packets, common game ports first, sending each distinct family query once per port and skipping addresses already found. (case `deep-scan-fakes`)
- N53 A challenge (`02-queries.md` rule 19) is answered once per address, at most 4096 per scan. (case `deep-scan-fakes`)
- N54 One row per address: an identify rule or GameSpy game name is authoritative, otherwise the game of the family without rules, otherwise the first game that accepts it. An authoritative answer replaces a guess. GameSpy and Quake 3 modes are mapped through the owning game's `modes` table. (case `lan-server-owner`)
- N54a Native answers naming their game by key are authoritative. Guesses prefer a game without rules whose LAN port matches the answering port before falling back to the first game of the family. A GameSpy name `ut2004` routes between UT2004, Killing Floor, and Red Orchestra by game type. (test core `lan_owner_matrix_test`)
- N54b Protocol 48 GoldSrc answers identify as Half-Life (Steam), while protocol 49 answers identify as Half-Life (Xash3D), across internet lists, LAN scans, and manual add-by-address. (test core `xash_list_test`)
- N55 A server on this machine appears once under the first private local address. (no case: machine dependent)

## Limits
- Ping sweep: at most `/22` per private network, 512 concurrent pings, 350 ms timeout, 30 s cache.
- Known hosts: 32 private IPv4 entries (`lan.knownHosts`). Known servers: 200 entries (`lan.knownServers`).
- Deep scan: at most 8 hosts, once per 10 minutes per host. Challenges: at most 4096 per scan.
- LAN search result cap: 16384 rows total, 1024 per host (16 X90c).

## Acceptance
Golden data: `tests/golden/09-lan/` (`sweep-range`, `known-servers`, `deep-scan-fakes`, `lan-server-owner`). Live check: `packages/rehlsw_core/tool/lan_check.dart`.
