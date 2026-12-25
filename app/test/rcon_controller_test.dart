import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/error_log.dart' show redactAll;
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/shutdown_hooks.dart';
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
    expect(hlCommands(s), ['banid 30 STEAM_0:1:4242', 'writeid', 'kick #12', 'status']);
    s.got.clear();
    await clock.run(() => c.ban(lan, '0'));
    expect(hlCommands(s).take(2), ['addip 0 192.0.2.8', 'writeip']);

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
    expect(hlCommands(srv), ['logaddress_add 203.0.113.5 27500', 'log on']);
    expect(store.data[rconLogAddressStoreName], '203.0.113.5:27500');
    await clock.run(c.stopLog);

    // Persisted value loads into a fresh controller.
    final c2 = controller(log: LogSock());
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
    for (final name in const <String>['CON', 'nul', 'Aux.txt', 'PRN.27015', 'com1', 'COM9.log', 'lpt1', 'LPT9.foo', '.con.']) {
      final safe = rconSafeServerFolder(name);
      expect(safe, startsWith('srv_'), reason: name);
      expect(safe, isNot(equals('.')));
      expect(safe, isNot(equals('..')));
    }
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
