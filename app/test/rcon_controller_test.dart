import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/error_log.dart' show redactAll;
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/shutdown_hooks.dart';
import 'package:rehlsw_core/io.dart' show FirewallDiagnosis, FirewallStatus;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'rcon_band_test.dart' show FakeRcon;
import 'support.dart';

const List<int> ff = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> b(String s) => latin1.encode(s);

const String q3Status = 'map: q3dm6\n'
    'num score ping name            lastmsg address               qport rate\n'
    '--- ----- ---- --------------- ------- --------------------- ----- -----\n'
    '  0    31   28 Ben                   0 203.0.113.41:27960     1234 25000\n'
    '  2    22   52 Hex                  50 203.0.113.63:27960     2048 25000\n';

const String hlStatus = 'hostname:  Retro CS Night\n'
    '#      name userid uniqueid frag time ping loss adr\n'
    '# 1 "Hex" 12 STEAM_0:1:4242 3 10:00 40 0 192.0.2.7:27005\n'
    '# 2 "Lan Guy" 13 STEAM_ID_LAN 1 05:00 20 0 192.0.2.8:27005\n';

ListRow row(String name, String host, int port, String game) => ListRow(rec(name, host, port, game: game), query: Endpoint(host, port));

/// A Quake 3 server on the fake network: password "secret".
FakeUdpServer q3Server(FakeNetwork net, {String host = '127.0.0.1', int port = 27960}) => net.udpServer(host, port)
  ..on([...ff, ...b('rcon secret status')], [
    [...ff, ...b('print\n$q3Status')],
  ])
  ..on([...ff, ...b('rcon secret version')], [
    [...ff, ...b('print\n"version" is:"ioq3 1.36_GIT linux-x86_64"\n')],
  ])
  ..onPrefix([...ff, ...b('rcon secret ')], [
    [...ff, ...b('print\nok\n')],
  ])
  ..onPrefix([...ff, ...b('rcon ')], [
    [...ff, ...b('print\nBad rconpassword.\n')],
  ]);

/// A GoldSrc server with challenge: password "pw"; every command answers from [answers] (prefix of the command), else "ok".
FakeUdpServer hlServer(FakeNetwork net, Map<String, String> answers, {String host = '127.0.0.1', int port = 27015}) {
  final s = net.udpServer(host, port)
    ..on([...ff, ...b('challenge rcon\n')], [
      [...ff, ...b('challenge rcon 77\n')],
    ]);
  for (final e in answers.entries) {
    s.on([...ff, ...b('rcon 77 "pw" ${e.key}\n')], [
      [...ff, 0x6C, ...b(e.value), 0],
    ]);
  }
  s.onPrefix([...ff, ...b('rcon 77 "pw" ')], [
    [...ff, 0x6C, ...b('ok\n'), 0],
  ]);
  return s;
}

/// The rcon commands a GoldSrc fake got (challenges left out).
List<String> hlCommands(FakeUdpServer s) => [
  for (final p in s.got)
    if (latin1.decode(p.sublist(4)).startsWith('rcon 77 "pw" ')) latin1.decode(p.sublist(4)).substring(13).trim(),
];

class LogSock implements LogSocket {
  final List<(Uint8List, Endpoint)> q = [];
  bool closed = false;
  @override
  String get address => '127.0.0.1';
  @override
  int get port => 40000;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await Future<void>.delayed(Duration.zero);
    return q.isEmpty ? null : q.removeAt(0);
  }

  @override
  void close() => closed = true;
}

void main() {
  late FakeClock clock;
  late FakeNetwork net;
  late MemStore store;
  late MemLibFs fs;
  final versions = <String>[];
  var changed = 0;

  RconController controller({LogSock? log}) => RconController(
    catalog: catalog,
    store: store,
    open: (host, port, pw, set, {user = ''}) => CoreRconLink(RconClient(net, clock, host, port, pw, set), openLog: (_) async => log),
    matches: MatchStore(fs, '/user/matches', now: () => DateTime(2026, 11, 27, 21, 14, 5)),
    onVersion: (r, v) => versions.add('${r.address} $v'),
    onChanged: (_) => changed++,
  );

  setUp(() {
    clock = FakeClock();
    net = FakeNetwork(clock);
    store = MemStore();
    fs = MemLibFs();
    versions.clear();
    changed = 0;
  });

  test('Connect: a wrong password fails and stores nothing; the right one with Remember connects, stores rconpw.HOST_PORT, reads the version (R15, R16, R42)', () async {
    q3Server(net);
    final c = controller()..follow(row('Red Rail Arena', '127.0.0.1', 27960, 'Quake 3 Arena'));
    expect(c.state, RconState.off);
    c
      ..password = 'wrong'
      ..remember = true;
    await clock.run(c.connect);
    expect(c.state, RconState.off);
    expect(c.status, 'Wrong Rcon password.');
    expect(c.statusBad, isTrue);
    expect(store.data, isEmpty);

    c.password = 'secret';
    await clock.run(c.connect);
    expect(c.state, RconState.connected);
    expect(c.status, 'Connected');
    expect(store.data, {'rconpw.127.0.0.1_27960': 'secret'});
    expect([for (final p in c.players) p.name], ['Ben', 'Hex']);
    expect(c.version, 'ioq3 1.36_GIT linux-x86_64');
    expect(versions, ['127.0.0.1:27960 ioq3 1.36_GIT linux-x86_64']);
    expect(c.console.lines, contains('> status'));
    expect(c.console.lines, contains('Version: ioq3 1.36_GIT linux-x86_64'));
    for (final l in c.console.lines) {
      expect(l, isNot(contains('secret')));
    }
  });

  test('Remember unticked: connecting again removes the kept password; another server disconnects and fills its own (R17, R42)', () async {
    q3Server(net);
    q3Server(net, port: 27961);
    store.data['rconpw.127.0.0.1_27961'] = 'secret';
    final c = controller()..follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    expect(c.password, '');
    expect(c.remember, isFalse);
    c
      ..password = 'secret'
      ..remember = true;
    await clock.run(c.connect);
    expect(store.data['rconpw.127.0.0.1_27960'], 'secret');
    c.disconnect();
    c.remember = false;
    await clock.run(c.connect);
    expect(store.data.containsKey('rconpw.127.0.0.1_27960'), isFalse);

    c.follow(row('B', '127.0.0.1', 27961, 'Quake 3 Arena'));
    expect(c.state, RconState.off);
    expect(c.players, isEmpty);
    expect(c.status, '');
    expect(c.password, 'secret');
    expect(c.remember, isTrue);
    // the same server again keeps the connection
    await clock.run(c.connect);
    final same = c.row;
    c.follow(row('B', '127.0.0.1', 27961, 'Quake 3 Arena'));
    expect(c.state, RconState.connected);
    expect(identical(c.row, same), isFalse);
  });

  test('a game without rcon data and an unsupported protocol say so, nothing is sent (R1, R2)', () async {
    final c = controller()..follow(row('X', '127.0.0.1', 5000, 'Minecraft'));
    c.password = 'pw';
    await clock.run(c.connect);
    expect(c.status, 'There is no rcon data for Minecraft.');
    expect(c.statusBad, isTrue);
    // R2: no catalog game has an unbuilt protocol; the panel text of an unknown one
    expect(notSupportedPanel('UNKNOWN'), 'Rcon protocol UNKNOWN is not supported yet. Supported: GoldSrc, Source, Quake 3, QuakeWorld, id Tech 4, Battlefield 1942, Battlefield 2, Frostbite, BattlEye, Hell Let Loose, Rust WebRCON, Medal of Honor, PunkBuster UCON, TrackMania (GBX).');
    c.follow(row('BF2', '127.0.0.1', 29900, 'Battlefield 2'));
    expect(c.needsUser, isFalse);
    expect(net.sentTo, isEmpty);
    // R14a: Battlefield 1942 needs the user name before anything is sent
    c.follow(row('BF', '127.0.0.1', 23000, 'Battlefield 1942'));
    expect(c.needsUser, isTrue);
    c.password = 'pw';
    await clock.run(c.connect);
    expect(c.status, 'Enter the rcon user name.');
    expect(net.sentTo, isEmpty);
    c.follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    c.password = 'a"b';
    await clock.run(c.connect);
    expect(c.status, 'The password must not contain quotes or control characters.');
    c.password = '';
    await clock.run(c.connect);
    expect(c.status, 'Enter the rcon password.');
    expect(net.sentTo, isEmpty);
  });

  test('console: typed commands shown without the password, up and down walk the history, (no answer) for silence (R18)', () async {
    q3Server(net);
    final c = controller()..follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    c.password = 'secret';
    await clock.run(c.connect);
    await clock.run(() => c.send('rcon_password secret'));
    await clock.run(() => c.send('g_gravity 800'));
    expect(c.console.lines, contains('> rcon_password ****'));
    expect(c.console.lines.where((l) => l == '> g_gravity 800').length, 1, reason: 'the command once, not echoed twice');
    for (final l in c.console.lines) {
      expect(l, isNot(contains('secret')));
    }
    expect(c.historyUp(), 'g_gravity 800');
    expect(c.historyUp(), 'g_gravity 800', reason: 'secret commands are never recalled as ****');
    expect(c.historyDown(), '');
    expect(changed, 2, reason: 'a command makes the list ask the server again (R24)');
  });

  test('historyUp and historyDown preserve unsent draft and leave empty history untouched', () async {
    q3Server(net);
    final c = controller()..follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    c.password = 'secret';
    await clock.run(c.connect);
    expect(c.hasSessionHistory, isFalse);
    expect(c.historyUp(current: 'partial'), 'partial');
    expect(c.historyDown(current: 'partial'), 'partial');

    await clock.run(() => c.send('status'));
    await clock.run(() => c.send('g_gravity 800'));
    expect(c.hasSessionHistory, isTrue);

    expect(c.historyUp(current: 'sv_draft'), 'g_gravity 800');
    expect(c.historyUp(current: 'g_gravity 800'), 'status');
    expect(c.historyDown(current: 'status'), 'g_gravity 800');
    expect(c.historyDown(current: 'g_gravity 800'), 'sv_draft');
    expect(c.historyDown(current: 'sv_draft'), 'sv_draft');
  });

  test('players: kick, ban by Steam id with write and kick, a LAN id banned by address; maps and change level; bans and unban (R19 to R24)', () async {
    final s = hlServer(net, {
      'status': hlStatus,
      'maps *': '-------------\nde_dust2.bsp\ncs_office.bsp\nde_dust2.bsp\n',
      'listip': '192.0.2.99 : permanent\n',
      'listid': '1 STEAM_0:0:555 : 30.0 min\n',
      'version': 'Protocol version 48\nExe version 1.1.2.7/Stdio (cstrike)\nExe build: 13:13:29 Aug 29 2018 (8196)\n',
    });
    final c = controller()..follow(row('Retro CS Night', '127.0.0.1', 27015, 'Half-Life (Steam)'));
    c.password = 'pw';
    await clock.run(c.connect);
    expect(c.state, RconState.connected, reason: c.status);
    expect(c.version, '1.1.2.7/Stdio (cstrike), build 8196');
    final hex = c.players.firstWhere((p) => p.name == 'Hex');
    final lan = c.players.firstWhere((p) => p.name == 'Lan Guy');
    s.got.clear();
    await clock.run(() => c.kick(hex));
    expect(hlCommands(s), ['kick #12', 'status']);
    s.got.clear();
    expect(await clock.run(() => c.ban(hex, 'x')), isFalse);
    expect(c.status, 'Ban minutes: a number, 0 = permanent.');
    expect(hlCommands(s), isEmpty);
    await clock.run(() => c.ban(hex, '30'));
    expect(hlCommands(s), ['banid 30 STEAM_0:1:4242 kick', 'writeid', 'status']);
    s.got.clear();
    await clock.run(() => c.ban(lan, '0'));
    expect(hlCommands(s).take(3), ['addip 0 192.0.2.8', 'kick #13', 'writeip']);

    await clock.run(c.loadMaps);
    expect([for (final m in c.maps) m.$2], ['cs_office', 'de_dust2']);
    expect(c.hasKickChange, isTrue);
    s.got.clear();
    await clock.run(() => c.changeLevel('de_dust2'));
    await clock.run(() => c.changeLevel('cs_office', kickAll: true));
    expect(hlCommands(s), ['changelevel de_dust2', 'map cs_office']);

    await clock.run(c.loadBans);
    expect([for (final x in c.bans) '${x.kind} ${x.value}'], ['IP 192.0.2.99', 'ID STEAM_0:0:555']);
    s.got.clear();
    await clock.run(() => c.unban(c.bans.last));
    expect(hlCommands(s).take(2), ['removeid STEAM_0:0:555', 'writeid']);
  });

  test('empty answers give the hints of R19, R22, R23', () async {
    hlServer(net, {'status': hlStatus, 'maps *': 'nothing here\n', 'listip': '\n', 'listid': '\n'});
    final c = controller()..follow(row('R', '127.0.0.1', 27015, 'Half-Life (Steam)'));
    c.password = 'pw';
    await clock.run(c.connect);
    await clock.run(c.loadMaps);
    await clock.run(c.loadBans);
    expect(c.mapsHint, 'No maps found (the server may not list them by rcon).');
    expect(c.bansHint, 'No bans.');
  });

  test('live log: lines from the server only, match stats, the match saved when the log stops, CSV export (R26 to R34)', () async {
    hlServer(net, {'status': hlStatus});
    final sock = LogSock();
    final c = controller(log: sock)..follow(row('R', '127.0.0.1', 27015, 'Half-Life (Steam)'));
    c.password = 'pw';
    await clock.run(c.connect);
    expect(c.canLog, isTrue);
    await clock.run(c.startLog);
    expect(c.logging, isTrue);
    expect(c.log.first, startsWith('Listening on 127.0.0.1:40000.'));
    List<int> pkt(String s) => [...ff, ...b('log L 11/27/2026 - 21:00:$s'), 0];
    sock.q
      ..add((Uint8List.fromList(pkt('00: Started map "de_dust2" (CRC "1")')), const Endpoint('127.0.0.1', 27015)))
      ..add((Uint8List.fromList(pkt('05: "Hex<12><STEAM_0:1:4242><CT>" killed "Ben<13><STEAM_0:1:1><TERRORIST>" with "ak47"')), const Endpoint('127.0.0.1', 27015)))
      ..add((Uint8List.fromList(pkt('06: "Evil<1><STEAM_0:1:9><CT>" killed "Hex<12><STEAM_0:1:4242><CT>" with "x"')), const Endpoint('198.51.100.1', 27015)));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(c.log.where((l) => l.contains('killed')).length, 1, reason: 'a packet of another address is dropped');
    final m = c.match!;
    expect(m.map, 'de_dust2');
    expect(m.players.firstWhere((p) => p.name == 'Hex').kills, 1);
    await clock.run(c.stopLog);
    expect(c.logging, isFalse);
    expect(sock.closed, isTrue);
    expect(fs.files('/user/matches').where((f) => f.endsWith('.json')).length, 1);
    final p = c.exportCsv();
    expect(p, endsWith('.csv'));
    expect(utf8.decode(fs.fileData.entries.firstWhere((e) => e.key.endsWith('.csv')).value.sublist(3)), startsWith('Server,Map,Start,End,Name,SteamID'));
  });

  test('Quake 3 servers have no live log; the Stats state says so (R26, R32)', () async {
    q3Server(net);
    final c = controller()..follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    c.password = 'secret';
    await clock.run(c.connect);
    expect(c.canLog, isFalse);
    expect(c.statsState, 'Quake 3 servers send no log over the network: no live stats.');
  });

  test('extra port: Battlefield connects to the rcon port (4711, checked), sends no status or version after; port and user kept per server (R15a, R16, R17, R42)', () async {
    final opened = <String>[];
    final links = <FakeRcon>[];
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (host, port, pw, set, {user = ''}) {
        opened.add('$host:$port $user ${set.protocol}');
        final l = FakeRcon(pw, set.protocol);
        links.add(l);
        return l;
      },
    )..follow(row('BF', '127.0.0.1', 14567, 'Battlefield 1942'));
    expect(c.needsPort, isTrue);
    expect(c.rconPort, '4711');
    c
      ..user = 'admin'
      ..password = 'secret'
      ..rconPort = '0';
    await clock.run(c.connect);
    expect(c.status, 'Rcon port: a number from 1 to 65535.');
    expect(c.statusBad, isTrue);
    expect(opened, isEmpty);
    c.rconPort = '4712';
    await clock.run(c.connect);
    expect(c.state, RconState.connected, reason: c.status);
    expect(opened, ['127.0.0.1:4712 admin BF']);
    expect(links.single.sent, ['status'], reason: 'only the connect command; BF knows no status or version');
    expect(store.data, {'rconport.127.0.0.1_14567': '4712', 'rconuser.127.0.0.1_14567': 'admin'}, reason: 'no password without Remember');

    // Battlefield 2: no user, the default port
    c.follow(row('BF2', '127.0.0.1', 16567, 'Battlefield 2'));
    expect([c.needsPort, c.needsUser, c.rconPort, c.user], [true, false, '4711', '']);
    c.password = 'secret';
    await clock.run(c.connect);
    expect(opened.last, '127.0.0.1:4711  BF2');
    expect(links.last.sent, ['status']);

    // back to the first: port and user filled in
    c.follow(row('BF', '127.0.0.1', 14567, 'Battlefield 1942'));
    expect([c.rconPort, c.user], ['4712', 'admin']);

    // Quake 3: the game port, no port field, status and version as before
    c.follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    expect(c.needsPort, isFalse);
    c.password = 'secret';
    await clock.run(c.connect);
    expect(opened.last, '127.0.0.1:27960  Q3');
    expect(links.last.sent, ['status', 'version']);
  });

  test('incoming server replies redact echoed passwords and Q3 rejects passwords with spaces', () async {
    final s = net.udpServer('127.0.0.1', 27965)
      ..on([...ff, ...b('rcon mysecret status')], [
        [...ff, ...b('print\n$q3Status')],
      ])
      ..on([...ff, ...b('rcon mysecret version')], [
        [...ff, ...b('print\n"version" is:"ioq3 1.36"\n')],
      ])
      ..on([...ff, ...b('rcon mysecret rconPassword')], [
        [...ff, ...b('print\n"rconPassword" is:"mysecret"\nrcon_password mysecret\n')],
      ]);
    final c = controller()..follow(row('Echo', '127.0.0.1', 27965, 'Quake 3 Arena'));
    c.password = 'bad pass';
    await clock.run(c.connect);
    expect(c.state, RconState.off);
    expect(c.status, 'The password must not contain spaces for this game.');
    expect(s.got, isEmpty);

    c.password = 'mysecret';
    await clock.run(c.connect);
    expect(c.state, RconState.connected);
    await clock.run(() => c.send('rconPassword'));
    expect(c.console.lines.any((l) => l.contains('****')), isTrue);
    for (final line in c.console.lines) {
      expect(line, isNot(contains('mysecret')), reason: 'incoming server reply leaked password: $line');
    }
  });

  test('live log advertiseAddress (NAT IP) is validated, persisted, and sent to the server', () async {
    final srv = hlServer(net, {'status': hlStatus});
    final sock = LogSock();
    final c = controller(log: sock)..follow(row('R', '127.0.0.1', 27015, 'Half-Life (Steam)'));
    addTearDown(c.dispose);
    c.password = 'pw';
    await clock.run(c.connect);

    // Invalid advertiseAddress is rejected before sending logaddress_add.
    srv.got.clear();
    c.logAddress = '203.0.113.5; quit';
    await clock.run(c.startLog);
    expect(c.logging, isFalse);
    expect(c.statusBad, isTrue);
    expect(hlCommands(srv), isEmpty);

    // Valid external IP:PORT is sent in logaddress_add and persisted.
    c.logAddress = '203.0.113.5:27500';
    await clock.run(c.startLog);
    expect(c.logging, isTrue);
    expect(c.logWhere, '203.0.113.5:27500');
    expect(hlCommands(srv), ['logaddress_add 203.0.113.5 27500', 'log on', 'mp_logmessages']);
    expect(store.data[rconLogAddressStoreName], '203.0.113.5:27500');
    await clock.run(c.stopLog);

    // Persisted value loads into a fresh controller.
    final c2 = controller(log: LogSock());
    addTearDown(c2.dispose);
    expect(c2.logAddress, '203.0.113.5:27500');
  });

  test('live log flood coalesces listener notifications instead of notifying per UDP packet', () async {
    hlServer(net, {'status': hlStatus});
    final sock = LogSock();
    final c = controller(log: sock)..follow(row('R', '127.0.0.1', 27015, 'Half-Life (Steam)'));
    addTearDown(c.dispose);
    c.password = 'pw';
    await clock.run(c.connect);
    await clock.run(c.startLog);

    var notifications = 0;
    c.addListener(() => notifications++);

    for (var i = 0; i < 80; i++) {
      final line = 'log L 11/27/2026 - 21:00:00: "Spam<$i>" say "flood $i"';
      sock.q.add((Uint8List.fromList([...ff, ...b(line), 0]), const Endpoint('127.0.0.1', 27015)));
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(c.log.where((l) => l.contains('flood')).length, 80);
    expect(notifications, lessThan(20));

    // Coalesced timer fires within ~80 ms.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(notifications, greaterThanOrEqualTo(1));
    await clock.run(c.stopLog);
  });

  test('live log, disk archive, and console redact RCON passwords, secret cvars, and CS2 HTTP tokens', () async {
    hlServer(net, {'status': hlStatus});
    final sock = LogSock();
    final c = controller(log: sock)
      ..follow(row('R', '127.0.0.1', 27015, 'Half-Life (Steam)'))
      ..setArchiveLogs(true);
    addTearDown(c.dispose);
    c.password = 'pw';
    await clock.run(c.connect);
    await clock.run(c.startLog);

    List<int> pkt(String s) => [...ff, ...b('log $s'), 0];
    sock.q
      ..add((Uint8List.fromList(pkt('L 12/23/2026 - 14:00:00: Rcon: "rcon 42 "mySecret99" status" from "1.2.3.4"')), const Endpoint('127.0.0.1', 27015)))
      ..add((Uint8List.fromList(pkt('L 12/23/2026 - 14:00:01: Server cvar "sv_password" = "joinSecret"')), const Endpoint('127.0.0.1', 27015)))
      ..add((Uint8List.fromList(pkt('L 12/23/2026 - 14:00:02: logaddress_add_http "http://1.2.3.4:27099/log/secretTok123/srv"')), const Endpoint('127.0.0.1', 27015)));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    final joinedLog = c.log.join('\n');
    expect(joinedLog, isNot(contains('mySecret99')));
    expect(joinedLog, isNot(contains('joinSecret')));
    expect(joinedLog, isNot(contains('secretTok123')));
    expect(joinedLog, contains('http://1.2.3.4:27099/log/****/srv'));

    final archiveEntry = fs.fileData.entries.firstWhere((e) => e.key.endsWith('.log') && !e.key.endsWith('.chat.log'));
    final archiveText = utf8.decode(archiveEntry.value);
    expect(archiveText, isNot(contains('mySecret99')));
    expect(archiveText, isNot(contains('joinSecret')));
    expect(archiveText, isNot(contains('secretTok123')));
    expect(archiveText, contains('http://1.2.3.4:27099/log/****/srv'));
    await clock.run(c.stopLog);
  });

  test('rconSafeServerFolder normalizes dots and prefixes Windows reserved device names', () {
    expect(rconSafeServerFolder(''), 'server');
    expect(rconSafeServerFolder('.'), 'server');
    expect(rconSafeServerFolder('..'), 'server');
    expect(rconSafeServerFolder('...'), 'server');
    expect(rconSafeServerFolder('.hidden.'), 'hidden');
    expect(rconSafeServerFolder('..foo..'), 'foo');
    for (final name in const <String>['CON', 'nul', 'Aux.txt', 'PRN.27015', 'com0', 'COM0.txt', 'com1', 'COM9.log', 'lpt0', 'LPT0.log', 'lpt1', 'LPT9.foo', '.con.']) {
      final safe = rconSafeServerFolder(name);
      expect(safe, startsWith('srv_'), reason: name);
      expect(safe, isNot(equals('.')));
      expect(safe, isNot(equals('..')));
    }
    expect(rconSafeServerFolder('CONIN\$'), 'CONIN_');
    expect(rconSafeServerFolder('CONOUT\$'), 'CONOUT_');
    expect(rconSafeServerFolder('COM0:27015'), 'COM0_27015');
    expect(rconSafeServerFolder('198.51.100.10:27015'), '198.51.100.10_27015');
    expect(extractHttpLogToken('http://127.0.0.1:27099/log/0123456789abcdef0123456789abcdef/srv'), '0123456789abcdef0123456789abcdef');
    expect(redactAll('raw token stays until registered'), 'raw token stays until registered');
  });

  test('RconDiskArchiver.flush refuses writing through symlink file or parent directory', () async {
    final dir = Directory.systemTemp.createTempSync('rehlsw-rcon-arch');
    addTearDown(() => dir.deleteSync(recursive: true));
    final fixedNow = DateTime(2026, 12, 24);
    final archiver = RconDiskArchiver(dataDir: dir.path, now: () => fixedNow);
    final logPath = archiver.logPath('198.51.100.5:27015');
    final logFile = File(logPath);
    logFile.parent.createSync(recursive: true);

    final victim = File('${dir.path}${Platform.pathSeparator}victim.log')..writeAsStringSync('keep');
    var createdFileLink = false;
    try {
      Link(logPath).createSync(victim.path);
      createdFileLink = true;
    } on FileSystemException {
      // Skip if OS refuses file symlink creation.
    }
    if (createdFileLink) {
      archiver.appendLog('198.51.100.5:27015', 'should not append');
      await archiver.flush();
      expect(victim.readAsStringSync(), 'keep');
    }

    final realDir = Directory('${dir.path}${Platform.pathSeparator}real_logs')..createSync();
    final linkServerDir = '${dir.path}${Platform.pathSeparator}logs${Platform.pathSeparator}198.51.100.6_27015';
    var createdDirLink = false;
    try {
      Link(linkServerDir).createSync(realDir.path);
      createdDirLink = true;
    } on FileSystemException {
      // Skip if OS refuses directory link creation.
    }
    if (createdDirLink) {
      archiver.appendLog('198.51.100.6:27015', 'should not append via dir link');
      await archiver.flush();
      expect(realDir.listSync(), isEmpty);
    }
  });

  test('non-idempotent commands never double-run on reconnect while read ops retry cleanly', () async {
    var connectCount = 0;
    final sentAll = <String>[];
    var failNextExec = false;
    var failNextPlayers = false;

    final c = RconController(
      catalog: catalog,
      store: store,
      open: (host, port, pw, set, {user = ''}) {
        connectCount++;
        return _ReconnectFakeLink(
          protocol: 'HL2',
          onExec: (cmd) {
            sentAll.add(cmd);
            if (failNextExec) {
              failNextExec = false;
              throw const RconError(rconLostMessage);
            }
          },
          onPlayers: () {
            sentAll.add('players');
            if (failNextPlayers) {
              failNextPlayers = false;
              throw const RconError(rconLostMessage);
            }
          },
        );
      },
    );
    addTearDown(c.dispose);
    c
      ..follow(row('CS2', '127.0.0.1', 27015, 'Counter-Strike 2'))
      ..password = 'pw';
    await c.connect();
    expect(connectCount, 1);

    // Mutating send loses connection after executing: reconnects, does NOT re-send the command.
    sentAll.clear();
    failNextExec = true;
    await c.send('kick #1');
    expect(connectCount, 2);
    expect(sentAll.where((s) => s == 'kick #1'), hasLength(1));
    expect(c.statusBad, isTrue);

    // Idempotent read (loadPlayers) loses connection: reconnects AND retries once.
    sentAll.clear();
    failNextPlayers = true;
    await c.loadPlayers();
    expect(connectCount, 3);
    expect(sentAll.where((s) => s == 'players'), hasLength(2));
  });

  test('RCON options persist via store, unticking Remember removes password, and traffic pause halts auto-status', () async {
    q3Server(net);
    final c = controller()..follow(row('A', '127.0.0.1', 27960, 'Quake 3 Arena'));
    addTearDown(c.dispose);
    c
      ..password = 'secret'
      ..setRemember(true)
      ..setUpnpEnabled(true)
      ..setRelogOnMapChange(true)
      ..setArchiveLogs(true)
      ..setLogBindPort(27555)
      ..setLogMode(RconLogAddressMode.internet)
      ..setAutoStatus(true, seconds: 45)
      ..setUndockedSplitRatio(0.55);
    await clock.run(c.connect);
    expect(store.data['rconpw.127.0.0.1_27960'], 'secret');

    // Unticking Remember removes the stored password immediately.
    c.setRemember(false);
    expect(store.data.containsKey('rconpw.127.0.0.1_27960'), isFalse);

    // Fresh controller reloads persisted options from the same store.
    final c2 = controller();
    addTearDown(c2.dispose);
    expect(c2.upnpEnabled, isTrue);
    expect(c2.relogOnMapChange, isTrue);
    expect(c2.archiveLogs, isTrue);
    expect(c2.logBindPort, 27555);
    expect(c2.logMode, RconLogAddressMode.internet);
    expect(c2.autoStatus, isTrue);
    expect(c2.autoStatusSeconds, 45);
    expect(c2.undockedSplitRatio, closeTo(0.55, 0.001));

    // Traffic pause stops auto-status immediately and resumes on unpause.
    RconController.setTrafficPaused(true);
    expect(RconController.isTrafficPaused, isTrue);
    RconController.setTrafficPaused(false);
    expect(RconController.isTrafficPaused, isFalse);
  });

  test('RconController registers ShutdownHooks to stop live log on exit and unregisters on dispose', () async {
    hlServer(net, const {'status': hlStatus});
    final sock = LogSock();
    final beforeHooks = ShutdownHooks.count;
    final c = controller(log: sock)..follow(row('HL', '127.0.0.1', 27015, 'Half-Life (Steam)'));
    expect(ShutdownHooks.count, beforeHooks + 1);
    c.password = 'pw';
    await clock.run(c.connect);
    await clock.run(c.startLog);
    expect(c.logging, isTrue);
    expect(sock.closed, isFalse);

    await clock.run(ShutdownHooks.runAll);
    expect(c.logging, isFalse);
    expect(sock.closed, isTrue);

    c.dispose();
    expect(ShutdownHooks.count, beforeHooks);
  });

  test('RconDiskArchiver enforces daily log/chat caps, 30-day & global quota pruning, RAM cap, shared instance, and NEVER touches crash files', () async {
    final dir = Directory.systemTemp.createTempSync('rehlsw-arch-caps');
    addTearDown(() => dir.deleteSync(recursive: true));
    final today = DateTime(2026, 12, 29);
    final warnings = <String>[];
    final archiver = RconDiskArchiver(
      dataDir: dir.path,
      now: () => today,
      maxDailyLogBytes: 80,
      maxDailyChatBytes: 60,
      maxArchiveBytes: 250,
      maxArchiveDays: 30,
      maxPendingBytes: 400,
      onWarning: warnings.add,
    );

    // Place a crash report directly inside <dataDir>/logs/ — must NEVER be touched by pruning.
    final logsRoot = Directory('${dir.path}${Platform.pathSeparator}logs')..createSync(recursive: true);
    final crashFile = File('${logsRoot.path}${Platform.pathSeparator}reHLSW_crash_20250101.txt')..writeAsStringSync('keep crash report');

    // Create an unrelated user folder inside logs/ without archive marker — pruning must NEVER delete it.
    final userBackupDir = Directory('${logsRoot.path}${Platform.pathSeparator}backups')..createSync(recursive: true);
    final userOldLog = File('${userBackupDir.path}${Platform.pathSeparator}2025-01-01.log')..writeAsStringSync('user backup');

    // Create old (>30d), medium (closed), invalid-date, and non-matching files in a server subfolder.
    final srvDir = Directory('${logsRoot.path}${Platform.pathSeparator}192.168.1.5_27015')..createSync(recursive: true);
    final oldLog = File('${srvDir.path}${Platform.pathSeparator}2026-11-01.log')..writeAsStringSync('o' * 120);
    final closed1 = File('${srvDir.path}${Platform.pathSeparator}2026-12-20.log')..writeAsStringSync('a' * 150);
    final closed2 = File('${srvDir.path}${Platform.pathSeparator}2026-12-25.log')..writeAsStringSync('b' * 150);
    final badDate = File('${srvDir.path}${Platform.pathSeparator}2024-13-45.log')..writeAsStringSync('bad date');
    final customTxt = File('${srvDir.path}${Platform.pathSeparator}notes.txt')..writeAsStringSync('keep notes');

    // Daily log cap writes [Daily log limit reached] once and stops appending.
    archiver.appendLog('192.168.1.5:27015', 'line1 ${'x' * 40}');
    archiver.appendLog('192.168.1.5:27015', 'line2 ${'y' * 40}');
    archiver.appendLog('192.168.1.5:27015', 'line3 ${'z' * 40}');
    // Daily chat cap writes [Daily log limit reached] once and stops appending.
    archiver.appendChat('192.168.1.5:27015', const RconChatMessage(timestamp: '20:00:00', sender: 'Alice', text: 'first message here'));
    archiver.appendChat('192.168.1.5:27015', const RconChatMessage(timestamp: '20:00:01', sender: 'Bob', text: 'second message hits cap'));
    await archiver.flush();

    final todayLog = File(archiver.logPath('192.168.1.5:27015')).readAsStringSync();
    expect(todayLog, contains('line1'));
    expect(todayLog, contains(RconDiskArchiver.dailyLimitMarker));
    expect(todayLog, isNot(contains('line3')));

    final todayChat = File(archiver.logPath('192.168.1.5:27015', chat: true)).readAsStringSync();
    expect(todayChat, contains('Alice'));
    expect(todayChat, contains(RconDiskArchiver.dailyLimitMarker));

    // Pruning deleted >30d log and oldest closed logs to fit quota, while preserving crash file, user backup dir, bad-date file, and notes.txt.
    expect(oldLog.existsSync(), isFalse);
    expect(closed1.existsSync(), isFalse);
    expect(closed2.existsSync(), isFalse);
    expect(crashFile.existsSync(), isTrue);
    expect(crashFile.readAsStringSync(), 'keep crash report');
    expect(userOldLog.existsSync(), isTrue);
    expect(badDate.existsSync(), isTrue);
    expect(customTxt.existsSync(), isTrue);

    // Pending RAM queue cap drops overflow and emits a one-time warning.
    for (var i = 0; i < 20; i++) {
      archiver.appendLog('192.168.1.9:27015', 'overflow-$i-${'q' * 50}');
    }
    expect(warnings, hasLength(1));
    await archiver.flush();

    // Shared instance per dataDir across controllers and spawnPopout.
    final s1 = RconDiskArchiver.sharedFor(dir.path);
    final s2 = RconDiskArchiver.sharedFor(dir.path);
    expect(identical(s1, s2), isTrue);
  });

  test('RconHistoryStore enforces 256 KB byte cap, writes atomically, and exposes clear()', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-hist-cap');
    addTearDown(() => dir.deleteSync(recursive: true));
    final hs = RconHistoryStore(dataDir: dir.path, maxBytes: 120);
    for (var i = 0; i < 20; i++) {
      hs.record('say command_$i');
    }
    final file = File('${dir.path}${Platform.pathSeparator}rcon-history.json');
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), lessThanOrEqualTo(120));
    expect(dir.listSync().where((e) => e.path.contains('.tmp.')), isEmpty);

    hs.clear();
    expect(hs.history.entries, isEmpty);
    final reloaded = RconHistoryStore(dataDir: dir.path, maxBytes: 120)..load();
    expect(reloaded.history.entries, isEmpty);
  });

  test('startLog buffers early lines arriving before startLog resolves (no startup race drop) and rate-limits @ admin alerts per sender', () async {
    final link = _EarlyLineFakeLink();
    final alerts = <RconChatMessage>[];
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (_, _, _, _, {user = ''}) => link,
      onAdminAlert: alerts.add,
      adminAlertCooldown: const Duration(seconds: 60),
    );
    addTearDown(c.dispose);
    c
      ..follow(row('LAN', '192.168.1.50', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    await c.startLog();

    expect(c.logging, isTrue);
    expect(c.log.any((l) => l.contains('Log file started')), isTrue);
    expect(c.logCompactStatus, 'Live');

    // Rapid @ alerts from the same sender are rate-limited; a different sender still fires.
    link.emit('L 12/29/2026 - 20:01:00: "Alice<1><STEAM_0:1:1><CT>" say "@help 1"');
    link.emit('L 12/29/2026 - 20:01:01: "Alice<1><STEAM_0:1:1><CT>" say "@help 2"');
    link.emit('L 12/29/2026 - 20:01:02: "Bob<2><STEAM_0:1:2><TERRORIST>" say "@help 3"');
    expect(c.chatMessages.where((m) => m.sender == 'Alice'), hasLength(2));
    expect(alerts.map((m) => m.text).toList(), ['@help 1', '@help 3']);
    expect(c.unreadAdminAlerts, 2);
  });

  test('ensureLog lazy auto-start, user pause, public-LAN silent skip, Start on connect, fixed-port fallback, quiet 15s diagnosis, and say local echo', () async {
    var fwCalls = 0;
    final link = _LazyFakeLink();
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (_, _, _, _, {user = ''}) => link,
      noLogTimeout: const Duration(milliseconds: 25),
      firewallChecker: ({required int port, String protocol = 'udp'}) async {
        fwCalls++;
        return FirewallDiagnosis(
          status: FirewallStatus.blocked,
          backend: 'Windows Firewall',
          port: port,
          protocol: protocol,
          summary: 'Blocked',
          allowCommand: 'allow $port',
        );
      },
    );
    addTearDown(c.dispose);

    // 1. Public server in LAN mode with empty logAddress: ensureLog skips silently with inline hint.
    c
      ..follow(row('Pub', '198.51.100.10', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    await c.ensureLog(fromTab: true);
    expect(c.logging, isFalse);
    expect(c.logAutoSkipHint, contains('LAN mode'));

    // Sending say while logging is off adds local echo and status note.
    await c.say('hello server');
    expect(c.chatMessages, hasLength(1));
    expect(c.chatMessages.single.isServer, isTrue);
    expect(c.chatMessages.single.text, 'hello server');
    expect(c.status, contains('live log is off'));

    // 2. LAN server: entering Chat/Log/Stats auto-starts live log; Stop pauses for current connection.
    c
      ..follow(row('LAN', '192.168.1.196', 27102, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    c.onWorkspaceTabSelected(1); // Chat tab (Log tab is NOT active)
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c.logging, isTrue);

    // Quiet 15s diagnosis: while Log tab is inactive, firewallChecker is NOT called and status becomes No log data received.
    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(fwCalls, 0);
    expect(c.logCompactStatus, 'No log data received');
    expect(c.log.any((l) => l.startsWith('[Diagnosis]')), isFalse);

    // Switching to Log tab runs firewallChecker ONCE and emits [Diagnosis]; first log line clears [Diagnosis] immediately.
    c.setLogTabActive(true);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(fwCalls, 1);
    expect(c.log.any((l) => l.startsWith('[Diagnosis]')), isTrue);
    link.emit('L 12/29/2026 - 20:05:00: Server say "live now"');
    expect(c.logCompactStatus, 'Live');
    expect(c.log.any((l) => l.startsWith('[Diagnosis]')), isFalse);

    // Switching away from Chat/Log/Stats to Console/Players keeps logging active.
    c.onWorkspaceTabSelected(0);
    expect(c.logging, isTrue);

    // Manual Stop pauses auto-start for the current connection; entering Chat does not restart until manual Start.
    await c.stopLog();
    expect(c.logging, isFalse);
    expect(c.logPausedByUser, isTrue);
    await c.ensureLog(fromTab: true);
    expect(c.logging, isFalse);

    // 3. Fixed port in use: LAN mode auto-falls back to port 0 with note; Internet mode without UPnP surfaces explicit error.
    link.busyPort = 27500;
    c
      ..setLogMode(RconLogAddressMode.lan)
      ..setLogBindPort(27500);
    await c.startLog();
    expect(c.logging, isTrue);
    expect(c.status, 'Port 27500 in use, using 41234');
    await c.stopLog();

    c
      ..setLogMode(RconLogAddressMode.internet)
      ..setLogAddress('203.0.113.5')
      ..setUpnpEnabled(false)
      ..setLogBindPort(27500);
    await c.startLog();
    expect(c.logging, isFalse);
    expect(c.logPortInUseError, 27500);
    await c.useAutoLogPort();
    expect(c.logging, isTrue);
    expect(c.logBindPort, 0);
    expect(c.logPortInUseError, isNull);
    await c.stopLog();

    // 4. Dropped packet telemetry surfaces when no valid lines arrive and clears to Live once valid lines flow.
    link.busyPort = 0;
    c.setLogMode(RconLogAddressMode.lan);
    await c.startLog();
    link.onLogDropped?.call(3, '172.18.0.1');
    expect(c.logCompactStatus, 'Ignored 3 packets from 172.18.0.1');
    link.emit('L 12/29/2026 - 20:06:00: Server say "real line"');
    expect(c.logCompactStatus, 'Live');
    await c.stopLog();
  });

  test('rconSafeServerFolder avoids long-hostname port collisions, redactRconSecrets masks dotted values, and parseLogStartedMap ignores chat spoofing', () {
    const longHost = 'very-long-dedicated-counter-strike-community-hostname-example.org';
    final f1 = rconSafeServerFolder('$longHost:27015');
    final f2 = rconSafeServerFolder('$longHost:27016');
    expect(f1.length, lessThanOrEqualTo(64));
    expect(f2.length, lessThanOrEqualTo(64));
    expect(f1, isNot(equals(f2)));

    expect(redactRconSecrets('sv_password alpha.beta'), 'sv_password ****');
    expect(redactRconSecrets('api_key tok.123.456; status'), 'api_key ****; status');

    expect(parseLogStartedMap('L 12/29/2026 - 20:00:00: Started map "de_dust2" (CRC "1")'), 'de_dust2');
    expect(parseLogStartedMap('L 12/29/2026 - 20:00:00: "Troll<1><STEAM_0:1:1><CT>" say "Started map "de_fake""'), isNull);
    expect(parseLogStartedMap('L 12/29/2026 - 20:00:00: Loading map "de_dust2"'), isNull);
  });

  test('RconDiskArchiver enforces global archive cap across today files', () async {
    final dir = Directory.systemTemp.createTempSync('rehlsw-arch-global');
    addTearDown(() => dir.deleteSync(recursive: true));
    final today = DateTime(2026, 12, 29);
    final archiver = RconDiskArchiver(
      dataDir: dir.path,
      now: () => today,
      maxDailyLogBytes: 100,
      maxArchiveBytes: 120,
    );
    archiver.appendLog('192.168.1.1:27015', 'a' * 70);
    archiver.appendLog('192.168.1.2:27015', 'b' * 70);
    await archiver.flush();
    // Global quota (120 bytes) is now exceeded by today's files -> subsequent writes today are blocked.
    archiver.appendLog('192.168.1.3:27015', 'c' * 40);
    await archiver.flush();
    expect(File(archiver.logPath('192.168.1.3:27015')).existsSync(), isFalse);
  });

  test('stale startLog, mid-start cancellation/undock handoff, _logWanted scoping, and explicit advertise port conflict', () async {
    final links = <_SlowStartFakeLink>[];
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (_, _, _, _, {user = ''}) {
        final l = _SlowStartFakeLink();
        links.add(l);
        return l;
      },
    );
    addTearDown(c.dispose);

    // 1. Stale startLog on server A finishing after switching to server B must NOT corrupt server B's active log.
    c
      ..follow(row('A', '192.168.1.10', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    expect(c.connected, isTrue);
    final startA = c.startLog();
    expect(c.startingLog, isTrue);

    c
      ..follow(row('B', '192.168.1.20', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    expect(c.connected, isTrue);
    final startB = c.startLog();
    links[1].completeStart('192.168.1.1:40002');
    await startB;
    expect(c.logging, isTrue);

    // Now server A's stale start resolves late: server B MUST stay logging, and link A must be stopped!
    links[0].completeStart('192.168.1.1:40001');
    await startA;
    expect(c.logging, isTrue);
    expect(links[0].stopCount, greaterThanOrEqualTo(1));

    // 2. Cancelling/suspending during an in-flight startLog stops the link once it resolves and resume restores auto-log.
    await c.stopLog();
    final inFlight = c.startLog();
    expect(c.startingLog, isTrue);
    final suspendFuture = c.suspendLogForPopout();
    links[1].completeStart('192.168.1.1:40003');
    await Future.wait(<Future<void>>[inFlight, suspendFuture]);
    expect(c.logging, isFalse);
    expect(c.logPausedByUser, isFalse);
    expect(links[1].stopCount, greaterThanOrEqualTo(2));
    // While suspended by popout, ensureLog stays off; resuming restores auto-log eligibility.
    await c.ensureLog(fromTab: true);
    expect(c.logging, isFalse);
    c.resumeLogAfterPopout();
    final resumed = c.ensureLog(fromTab: true);
    links[1].completeStart('192.168.1.1:40004');
    await resumed;
    expect(c.logging, isTrue);
    await c.stopLog();

    // 3. _logWanted does not leak to a new server when user returned to Console tab before switching servers.
    c.onWorkspaceTabSelected(0); // Console tab
    c
      ..follow(row('C', '192.168.1.30', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    expect(c.connected, isTrue);
    expect(c.logWanted, isFalse);
    expect(c.logging, isFalse);
    expect(c.startingLog, isFalse);

    // 4. LAN mode with explicit IP:PORT in logAddress must NOT silently fall back to a random port.
    links.last.busyPort = 27500;
    c
      ..setLogMode(RconLogAddressMode.lan)
      ..setLogAddress('192.168.1.1:27500')
      ..setLogBindPort(27500);
    await c.startLog();
    expect(c.logging, isFalse);
    expect(c.logPortInUseError, 27500);
  });

  test('_execSensitive redacts server password from console, history, and error messages', () async {
    final sent = <String>[];
    var failNext = false;
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (host, port, pw, set, {user = ''}) => _SensitiveFakeLink(
        onExec: (cmd) {
          sent.add(cmd);
          if (failNext) {
            throw RconError('Server rejected command: $cmd');
          }
          return 'echo $cmd';
        },
      ),
    )..follow(row('CS 1.6', '127.0.0.1', 27015, 'Counter-Strike 1.6'));
    c.password = 'adminpw';
    await c.connect();
    expect(c.connected, isTrue);

    const secretPw = 'MyUltraSecretMatchPw99';
    expect(await c.setServerPassword(secretPw), isTrue);
    expect(sent.last, 'sv_password "$secretPw"');
    expect(c.status, 'Server password updated.');
    expect(c.console.lines.any((l) => l.contains(secretPw)), isFalse);
    expect(c.console.lines.any((l) => l.contains('sv_password "****"')), isTrue);
    expect(c.persistentHistory.any((h) => h.contains(secretPw)), isFalse);
    expect(c.historyUp(), isEmpty);

    // Error echoing password must also be redacted.
    failNext = true;
    expect(await c.setServerPassword(secretPw), isFalse);
    expect(c.status.contains(secretPw), isFalse);
    expect(c.status.contains('****'), isTrue);
    expect(c.console.lines.any((l) => l.contains(secretPw)), isFalse);

    failNext = false;
    expect(await c.clearServerPassword(), isTrue);
    expect(sent.last, 'sv_password ""');
    expect(c.status, 'Server password cleared.');

    // Explicit server rejection (e.g. Unknown command or Frostbite InvalidArguments) returns false.
    final rej = RconController(
      catalog: catalog,
      store: store,
      open: (host, port, pw, set, {user = ''}) => _SensitiveFakeLink(
        protocol: 'BF3',
        onExec: (_) => 'InvalidArguments',
      ),
    )..follow(row('BF3', '127.0.0.1', 25200, 'Battlefield 3'));
    rej
      ..password = 'adminpw'
      ..rconPort = '47200';
    await rej.connect();
    expect(await rej.setServerPassword('secret99'), isFalse);
    expect(rej.statusBad, isTrue);
    expect(rej.status, 'The server rejected the password change.');
    rej.dispose();
    c.dispose();
  });

  test('BattlEye unban re-fetches bans inside _guard and aborts when the ban list changed', () async {
    final liveBans = <RconBan>[
      const RconBan('ID', 'abcdef0123456789abcdef0123456789', 'perm Aimbot', removeKey: '0'),
      const RconBan('IP', '203.0.113.55', 'perm Griefing', removeKey: '1'),
    ];
    final unbanned = <RconBan>[];
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (host, port, pw, set, {user = ''}) => _BeFakeLink(
        bansSupplier: () => List<RconBan>.of(liveBans),
        onUnban: unbanned.add,
      ),
    )..follow(row('Arma 3', '127.0.0.1', 2302, 'Arma 3'));
    c
      ..password = 'secret'
      ..rconPort = '2306';
    await c.connect();
    await c.loadBans();
    expect(c.bans.length, 2);

    // Ban list shifts before unban: index 1 moves to 0 -> re-resolution sends live index 0!
    final selected = c.bans[1];
    liveBans
      ..clear()
      ..add(const RconBan('IP', '203.0.113.55', 'perm Griefing', removeKey: '0'));
    await c.unban(selected);
    expect(unbanned.length, 1);
    expect(unbanned.single.removeKey, '0');

    // Ban disappears -> aborts cleanly with error, nothing unbanned.
    unbanned.clear();
    liveBans.clear();
    await c.unban(selected);
    expect(unbanned, isEmpty);
    expect(c.statusBad, isTrue);
    expect(c.status, 'Ban list changed on the server. Refresh and select the ban again.');
    c.dispose();
  });

  test('MINECRAFT/ARK/GBX CoreRconLink: canLog=false, goldsrcFallback=false, cvarlist skipped, GBX/MC manual bans & ARK manual unban', () async {
    final gbxSet = rconSetFor(catalog, catalog.byKey('trackmania_nf'))!.$1;
    final mcSet = rconSetFor(catalog, catalog.byKey('minecraft'))!.$1;
    final arkSet = rconSetFor(catalog, catalog.byKey('ark_evolved'))!.$1;

    // Non-status HL2 games disable live log and GoldSrc UDP fallback.
    final mcClient = RconClient(net, clock, '127.0.0.1', 25575, 'pw', mcSet, gameKey: 'minecraft', setKey: 'MINECRAFT');
    final mcLink = CoreRconLink(mcClient);
    expect(mcLink.canLog, isFalse);

    // Permanent-only enforcement on MINECRAFT & GBX.
    await expectLater(
      mcLink.addManualBan('Steve_01', 15, byIp: false),
      throwsA(isA<RconError>().having((e) => e.message, 'm', 'This game only supports permanent bans.')),
    );
    await expectLater(
      mcLink.addManualBan('@a', 0, byIp: false),
      throwsA(isA<RconError>().having((e) => e.message, 'm', 'Enter a valid player name or login.')),
    );

    // GBX login validation in CoreRconLink.addManualBan.
    final gbxLink = CoreRconLink(RconClient(net, clock, '127.0.0.1', 5000, 'pw', gbxSet));
    await expectLater(
      gbxLink.addManualBan('bad space', 0, byIp: false),
      throwsA(isA<RconError>().having((e) => e.message, 'm', 'Enter a valid player name or login.')),
    );

    // ARK manual unban plan + controller cvarlist skipped when !knowsStatus.
    final arkSent = <String>[];
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (host, port, pw, set, {user = ''}) => _ArkFakeLink(arkSet, arkSent),
    )..follow(row('ARK Island', '127.0.0.1', 7777, 'ARK: Survival Evolved'));
    c
      ..password = 'pw'
      ..rconPort = '27020';
    await c.connect();
    await c.fetchServerCommands();
    expect(arkSent.contains('cvarlist'), isFalse);
    expect(c.canListBans, isFalse);
    expect(c.canManualUnban, isTrue);
    expect(await c.unbanManual('76561198012345678', byIp: false), isTrue);
    expect(arkSent.last, 'UnbanPlayer 76561198012345678');
    c.dispose();
  });

  test('M1: redacts server password echoes in Live Log + disk archive, multi-arg auth commands, and GetServerPassword replies', () async {
    expect(
      redactRconSecrets('L 01/01/2027 - 12:00:00: Rcon: "rcon 42 "oldrcon" sv_password "newjoin"" from "1.2.3.4:5"'),
      'L 01/01/2027 - 12:00:00: Rcon: "rcon 42 "****" sv_password "****"" from "1.2.3.4:5"',
    );
    expect(
      redactRconSecrets('L 01/01/2027 - 12:00:00: rcon from "1.2.3.4:5": command "sv_password newjoin"'),
      'L 01/01/2027 - 12:00:00: rcon from "1.2.3.4:5": command "sv_password ****"',
    );
    expect(redactRconSecrets('ChangeAuthPassword SuperAdmin secret2'), 'ChangeAuthPassword SuperAdmin ****');
    expect(redactRconSecrets('Authenticate SuperAdmin secret3'), 'Authenticate SuperAdmin ****');
    expect(redactRconSecrets('Server password updated.'), 'Server password updated.');
    // GoldSrc cvar reply without colon and admin-mod cvar wrappers.
    expect(redactRconSecrets('"sv_password" is "abcd"'), '"sv_password" is "****"');
    expect(redactRconSecrets('command "sm_cvar sv_password newpw"'), 'command "sm_cvar sv_password ****"');
    expect(redactRconSecrets('command "amx_cvar sv_password newpw"'), 'command "amx_cvar sv_password ****"');
    // Structural redaction runs before literal secret substitution so short secret 'pass' cannot break sv_password redaction.
    final hlShort = redactRconSecrets('Rcon: "rcon 42 "pass" sv_password "different""', password: 'pass');
    expect(hlShort, isNot(contains('different')));
    expect(hlShort, isNot(contains('pass')));
    final srcShort = redactRconSecrets('rcon from "1.2.3.4:5": command "sv_password different"', extraSecrets: const ['pass']);
    expect(srcShort, isNot(contains('different')));
    expect(srcShort, isNot(contains('pass')));
    // Multi-command batch secret/query detection (`\n` and `;`) and non-secret sv_rcon_maxfailures exclusion.
    expect(isSecretCommandLine(r'status\nlogin hunter2', protocol: 'HL'), isTrue);
    expect(isPasswordQueryCommand(r'admin.listPlayers all\nvars.gamePassword', protocol: 'BF3'), isTrue);
    expect(isPasswordQueryCommand('sv_rcon_maxfailures', protocol: 'HL2'), isFalse);
    expect(isStorableSessionSecret('0'), isFalse);
    expect(isStorableSessionSecret('5'), isFalse);
    expect(isStorableSessionSecret('OK'), isFalse);
    expect(isStorableSessionSecret('ClanMatch2027'), isTrue);

    final dir = Directory.systemTemp.createTempSync('rehlsw-m1-arch-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final archiver = RconDiskArchiver(dataDir: dir.path);
    final link = _LazyFakeLink();
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, _, _, {user = ''}) => link,
      archiver: archiver,
    )
      ..archiveLogs = true
      ..follow(row('SecretSrv', '198.51.100.77', 27015, 'Half-Life (Steam)'));
    addTearDown(c.dispose);
    c.password = 'adminpw';
    await c.connect();
    await c.startLog();
    expect(c.logging, isTrue);

    const freshPw = 'ClanMatch2027';
    expect(await c.setServerPassword(freshPw), isTrue);

    // Plaintext server log echo (even without cvar prefix) is scrubbed from Live Log and disk archive.
    link.emit('L 01/01/2027 - 12:00:01: Rcon: "rcon 99 "adminpw" sv_password "$freshPw"" from "1.2.3.4:5"');
    link.emit('L 01/01/2027 - 12:00:02: server echoed $freshPw in custom plugin');
    await archiver.flush();
    expect(c.log.any((l) => l.contains(freshPw)), isFalse);
    final archivedPath = archiver.logPath(row('SecretSrv', '198.51.100.77', 27015, 'Half-Life (Steam)').key);
    final archivedText = File(archivedPath).readAsStringSync();
    expect(archivedText, isNotEmpty);
    expect(archivedText, isNot(contains(freshPw)));

    // Disconnect clears ephemeral session secret redactor so future debug logs are not poisoned.
    expect(redactAll('leaked $freshPw'), isNot(contains(freshPw)));
    c.disconnect();
    expect(redactAll('plain $freshPw'), contains(freshPw));

    // Multi-arg auth commands, multi-command batches, and password getter replies are masked without poisoning logs.
    final sensitiveLink = _SensitiveFakeLink(
      protocol: 'GBX',
      onExec: (cmd) {
        if (cmd == 'GetServerPassword') return 'PlainTmPass99';
        if (cmd == 'sv_rcon_maxfailures') return '5';
        return 'OK';
      },
    );
    final c2 = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, _, _, {user = ''}) => sensitiveLink,
    )..follow(row('TM', '198.51.100.78', 2350, 'TrackMania Nations Forever'));
    addTearDown(c2.dispose);
    c2.password = 'adminpw';
    await c2.connect();
    await c2.send('ChangeAuthPassword SuperAdmin NewSuperPw');
    await c2.send('Authenticate SuperAdmin SomeAuthPw');
    await c2.send('GetServerPassword');
    await c2.send('sv_rcon_maxfailures');
    await c2.send('echo count 5 OK');
    for (final line in c2.console.lines) {
      expect(line, isNot(contains('NewSuperPw')));
      expect(line, isNot(contains('SomeAuthPw')));
      expect(line, isNot(contains('PlainTmPass99')));
    }
    expect(c2.console.lines, contains('> ChangeAuthPassword ****'));
    expect(c2.console.lines, contains('> Authenticate ****'));
    expect(c2.console.lines, contains('****'));
    expect(c2.console.lines.any((l) => l.contains('echo count 5 OK')), isTrue, reason: '5 and OK must not poison console');
  });

  test('M2: BattlEye temporary ban unbanning matches countdown minutes and rejects longer or different bans', () async {
    const guid = '0123456789abcdef0123456789abcdef';
    var currentBans = <RconBan>[
      const RconBan('ID', guid, '30 Teamkill', removeKey: '5'),
    ];
    final unbanned = <RconBan>[];
    final beLink = _BeFakeLink(
      bansSupplier: () => currentBans,
      onUnban: (b) => unbanned.add(b),
    );
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, _, _, {user = ''}) => beLink,
    )..follow(row('Arma3', '198.51.100.88', 2302, 'Arma 3'));
    addTearDown(c.dispose);
    c.password = 'secret';
    await c.connect();
    await c.loadBans();
    final selected = c.bans.single;

    // 1 minute ticks down and an earlier ban expires, shifting removeKey 5 -> 4.
    currentBans = const <RconBan>[
      RconBan('ID', guid, '29 Teamkill', removeKey: '4'),
    ];
    await c.unban(selected);
    expect(unbanned, hasLength(1));
    expect(unbanned.single.removeKey, '4');

    // Longer replacement ban (60 > 30) or permanent ban must be refused.
    unbanned.clear();
    currentBans = const <RconBan>[
      RconBan('ID', guid, '60 Teamkill', removeKey: '4'),
    ];
    await c.unban(selected);
    expect(unbanned, isEmpty);
    expect(c.statusBad, isTrue);

    currentBans = const <RconBan>[
      RconBan('ID', guid, 'perm Teamkill', removeKey: '4'),
    ];
    await c.unban(selected);
    expect(unbanned, isEmpty);

    // Ambiguous overlapping temporary bans (#5 30 -> #4 29, #6 31 -> #5 30) must refuse instead of unbanning #5.
    currentBans = const <RconBan>[
      RconBan('ID', guid, '29 Teamkill', removeKey: '4'),
      RconBan('ID', guid, '30 Teamkill', removeKey: '5'),
    ];
    await c.unban(selected);
    expect(unbanned, isEmpty);
    expect(c.statusBad, isTrue);
  });

  test('L1: rconSamePlayer matches Frostbite EA GUID across slot shift while enforcing slot match on Steam games', () {
    const eaGuid = 'EA_0123456789ABCDEF0123456789ABCDEF';
    expect(
      rconSamePlayer(
        const RconPlayer('2', 'Alpha', eaGuid, '30', ''),
        const RconPlayer('1', 'Alpha', eaGuid, '32', ''),
      ),
      isTrue,
    );
    expect(
      rconSamePlayer(
        const RconPlayer('', 'Alpha', eaGuid, '30', ''),
        const RconPlayer('', 'Alpha', eaGuid, '32', ''),
      ),
      isTrue,
    );
    expect(
      rconSamePlayer(
        const RconPlayer('5', 'Alice', 'STEAM_0:0:12345', '20', '198.51.100.1:27005'),
        const RconPlayer('6', 'Alice', 'STEAM_0:0:12345', '20', '198.51.100.1:27005'),
      ),
      isFalse,
      reason: 'slot-kicked games must not treat a reconnected player on a new slot as the same slot target',
    );
  });
}

class _SensitiveFakeLink extends FakeRcon {
  _SensitiveFakeLink({required this.onExec, String protocol = 'HL'}) : super('adminpw', protocol);
  final String Function(String cmd) onExec;

  @override
  Future<String> connect() async => hlStatus;
  @override
  Future<String> exec(String command) async {
    traffic?.call('> ', command);
    final res = onExec(command);
    traffic?.call('< ', res);
    return res;
  }
}

class _BeFakeLink extends FakeRcon {
  _BeFakeLink({required this.bansSupplier, required this.onUnban}) : super('secret', 'BE');
  final List<RconBan> Function() bansSupplier;
  final void Function(RconBan b) onUnban;

  @override
  Future<String> connect() async => '';
  @override
  Future<List<RconBan>> bans() async => bansSupplier();
  @override
  Future<String> unban(RconBan b) async {
    onUnban(b);
    return 'ok';
  }
}

class _ArkFakeLink extends FakeRcon {
  _ArkFakeLink(this.set, this.recorded) : super('pw', 'HL2');
  final RconSet set;
  final List<String> recorded;

  @override
  bool get canLog => false;
  @override
  Future<String> connect() async => 'No Players Connected';
  @override
  Future<String> exec(String command) async {
    recorded.add(command);
    return 'ok';
  }
}

class _SlowStartFakeLink extends FakeRcon implements RconLogConfig {
  _SlowStartFakeLink() : super('secret', 'HL');
  Completer<String>? _pending;
  int stopCount = 0;
  int busyPort = 0;

  @override
  int bindPort = 0;
  @override
  RconLogAddressMode addressMode = RconLogAddressMode.lan;
  @override
  String gameId = '';
  @override
  int appId = 0;
  @override
  Future<String?> Function(String localIp, int localPort, String protocol)? beforeLogRegister;
  @override
  bool get isHttpLog => false;
  @override
  int get listeningPort => bindPort > 0 ? bindPort : 40001;
  @override
  String get listeningProtocol => 'udp';

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    if (busyPort > 0 && bindPort == busyPort) {
      throw RconLogPortInUseError(bindPort);
    }
    final c = Completer<String>();
    _pending = c;
    return c.future;
  }

  void completeStart(String where) {
    final c = _pending;
    _pending = null;
    if (c != null && !c.isCompleted) {
      c.complete(where);
    }
  }

  @override
  Future<void> stopLog() async {
    stopCount++;
    await super.stopLog();
  }

  @override
  Future<void> relog() async {}
}

class _EarlyLineFakeLink extends FakeRcon {
  _EarlyLineFakeLink() : super('secret', 'HL');
  void Function(String)? _onLine;

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    _onLine = onLine;
    // Emit an early packet synchronously BEFORE startLog resolves!
    onLine('L 12/29/2026 - 20:00:00: Log file started (file "logs/L1229000.log") (game "cstrike")');
    await Future<void>.delayed(Duration.zero);
    return '192.168.1.10:40000';
  }

  void emit(String line) => _onLine?.call(line);
}

class _LazyFakeLink extends FakeRcon implements RconLogConfig, RconLogTelemetry {
  _LazyFakeLink() : super('secret', 'HL');
  void Function(String)? _onLine;
  int busyPort = 0;

  @override
  int bindPort = 0;
  @override
  RconLogAddressMode addressMode = RconLogAddressMode.lan;
  @override
  String gameId = '';
  @override
  int appId = 0;
  @override
  Future<String?> Function(String localIp, int localPort, String protocol)? beforeLogRegister;
  @override
  bool get isHttpLog => false;
  @override
  int get listeningPort => bindPort > 0 ? bindPort : 41234;
  @override
  String get listeningProtocol => 'udp';
  @override
  int droppedPackets = 0;
  @override
  String lastDroppedHost = '';
  @override
  void Function(int count, String host)? onLogDropped;
  @override
  void Function(String note)? onLogNote;

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    if (busyPort > 0 && bindPort == busyPort) {
      throw RconLogPortInUseError(bindPort);
    }
    _onLine = onLine;
    return '192.168.1.10:$listeningPort';
  }

  void emit(String line) => _onLine?.call(line);

  @override
  Future<bool> ensureChatLogging() async => false;

  @override
  Future<void> relog() async {}
}

class _ReconnectFakeLink extends FakeRcon {
  _ReconnectFakeLink({required String protocol, required this.onExec, required this.onPlayers}) : super('pw', protocol);
  final void Function(String cmd) onExec;
  final void Function() onPlayers;

  @override
  Future<String> connect() async => '';
  @override
  Future<String> version() async => '';
  @override
  Future<String> exec(String command) async {
    onExec(command);
    return 'ok';
  }

  @override
  Future<List<RconPlayer>> players() async {
    onPlayers();
    return const <RconPlayer>[];
  }
}
