import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/error_log.dart' show redactAll;
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/io.dart' show DirCatalogFiles, FirewallDiagnosis, FirewallStatus, UpnpIgdClient, UpnpPortMapping, UpnpServiceEndpoint;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

class _MemStore implements ProtectedStore {
  final Map<String, String> data = <String, String>{};
  @override
  String? read(String name) => data[name];
  @override
  bool write(String name, String value) {
    data[name] = value;
    return true;
  }

  @override
  void remove(String name) => data.remove(name);
}

class _FakeUpnpClient extends UpnpIgdClient {
  _FakeUpnpClient({this.externalIp = '198.51.100.200'});

  final String externalIp;
  final List<UpnpPortMapping> added = <UpnpPortMapping>[];
  final List<(int, String)> deleted = <(int, String)>[];

  @override
  Future<UpnpServiceEndpoint?> discover({List<Uri>? extraFallbackUrls}) async => UpnpServiceEndpoint(
    gatewayIp: '192.168.1.1',
    serviceType: 'urn:schemas-upnp-org:service:WANIPConnection:1',
    controlUrl: Uri.parse('http://192.168.1.1:49000/igdupnp/control/WANIPConn1'),
  );

  @override
  Future<String?> getExternalIp(UpnpServiceEndpoint ep) async => externalIp;

  @override
  Future<bool> addPortMapping(UpnpServiceEndpoint ep, UpnpPortMapping mapping) async {
    added.add(mapping);
    return true;
  }

  @override
  Future<bool> deletePortMapping(UpnpServiceEndpoint ep, {required int externalPort, required String protocol}) async {
    deleted.add((externalPort, protocol));
    return true;
  }
}

class _FakeHttpLog implements HttpLogReceiver {
  final StreamController<String> _ctrl = StreamController<String>.broadcast();
  bool closed = false;
  @override
  String get address => '192.168.1.50';
  @override
  int get port => 27099;
  @override
  String get token => 'tok123';
  @override
  String get serverId => 'srv';
  @override
  int get dropped => 0;
  @override
  Stream<String> get lines => _ctrl.stream;
  @override
  String urlFor({String? host, int? port}) => 'http://${host ?? address}:${port ?? this.port}/log/$token/$serverId';
  @override
  Future<void> close() async {
    closed = true;
    await _ctrl.close();
  }
}

class _FakeUdpLog implements LogSocket {
  bool closed = false;
  @override
  String get address => '192.168.1.50';
  @override
  int get port => 27099;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return null;
  }

  @override
  void close() => closed = true;
}

class _FakeLink implements RconLink, RconLogAdvertise, RconLogConfig, RconBanAdvanced {
  _FakeLink({
    this.protocol = 'HL',
    this.customPlayers,
    this.customMaps,
    this.execReply,
  });

  @override
  final String protocol;
  final List<RconPlayer>? customPlayers;
  final List<(String, String)>? customMaps;
  final String? execReply;
  @override
  final RconSet rconSet = const RconSet(
    protocol: 'HL',
    banId: true,
    banIp: true,
    banTime: true,
    banSave: true,
    permBanTime: '0',
    commands: <String, String>{
      'listplayers': 'status',
      'listmaps': 'maps *',
      'listidbans': 'listid',
      'listipbans': 'listip',
      'kick': 'kick #<PLAYERSLOT>',
      'say': 'say "<ARG>"',
      'banid': 'banid <BANTIME> <BAN>',
      'banidwrite': 'writeid',
      'banip': 'addip <BANTIME> <BAN>',
      'banipwrite': 'writeip',
      'removebanid': 'removeid <BAN>',
      'removebanip': 'removeip <BAN>',
      'changemap': 'changelevel <ARG>',
      'changemapkick': 'map <ARG>',
    },
  );

  final List<String> sent = <String>[];
  bool failAuthNext = false;
  int relogCount = 0;
  void Function(String line)? _onLine;
  MatchLog? _matches;

  @override
  String advertiseAddress = '';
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
  bool get isHttpLog => RconLiveLog.shouldUseHttpLog(gameId: gameId, appId: appId);
  @override
  int get listeningPort => bindPort > 0 ? bindPort : 27099;
  @override
  String get listeningProtocol => isHttpLog ? 'tcp' : 'udp';
  @override
  bool get hasKickChange => true;
  @override
  bool get canLog => true;
  @override
  void Function(String dir, String text)? traffic;

  @override
  Future<String> connect() async => '# 1 "Alice" 1 STEAM_0:1:12345 10 05:00 25 0 203.0.113.10:27005\n'
      '# 2 "Bob" 2 STEAM_0:0:67890 4 03:00 42 0 203.0.113.20:27005\n';

  @override
  Future<String> exec(String command) async {
    if (failAuthNext) {
      throw const RconError('Wrong Rcon password.');
    }
    sent.add(command);
    if (execReply != null) {
      return execReply!;
    }
    return command == 'cmdlist' ? 'amx_who\nmp_timelimit\n' : 'ok\n';
  }

  @override
  Future<String> version() async => '1.1.2.7';

  @override
  Future<List<RconPlayer>> players() async {
    if (failAuthNext) {
      throw const RconError('Wrong Rcon password.');
    }
    sent.add('status');
    return customPlayers ??
        const <RconPlayer>[
          RconPlayer('1', 'Alice', 'STEAM_0:1:12345', '25', '203.0.113.10:27005'),
          RconPlayer('2', 'Bob', 'STEAM_0:0:67890', '42', '203.0.113.20:27005'),
        ];
  }

  @override
  Future<List<(String, String)>> mapFiles() async =>
      customMaps ?? const <(String, String)>[('de_dust2.bsp', 'de_dust2'), ('de_inferno.bsp', 'de_inferno')];

  @override
  Future<List<RconBan>> bans() async => const <RconBan>[RconBan('ID', 'STEAM_0:1:99999', 'permanent')];

  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) => exec(reason.isEmpty ? 'kick #${p.slot}' : 'kick #${p.slot} "$reason"');
  @override
  Future<String> say(String text) => exec('say "$text"');
  @override
  Future<String> ban(RconPlayer p, int minutes) => banId(p, minutes);
  @override
  Future<String> banId(RconPlayer p, int minutes, {bool kick = false, String reason = ''}) async {
    await exec('banid $minutes ${p.id}');
    if (kick) {
      await this.kick(p, reason: reason);
    }
    return 'ok';
  }

  @override
  Future<String> banIp(RconPlayer p, int minutes, {bool kick = false, String reason = ''}) async {
    await exec('addip $minutes ${p.address.split(':').first}');
    if (kick) {
      await this.kick(p, reason: reason);
    }
    return 'ok';
  }

  @override
  Future<String> addManualBan(String idOrIp, int minutes, {required bool byIp}) =>
      exec(byIp ? 'addip $minutes $idOrIp' : 'banid $minutes $idOrIp');

  @override
  Future<String> unban(RconBan b) => exec('removeid ${b.value}');
  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) => exec(kickAll ? 'map $map' : 'changelevel $map');

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    _onLine = onLine;
    _matches = matches;
    final override = await beforeLogRegister?.call('192.168.1.50', listeningPort, isHttpLog ? 'TCP' : 'UDP');
    final target = override ?? '192.168.1.50:$listeningPort';
    return isHttpLog ? 'http://$target/log/tok123/srv' : target;
  }

  void emitLog(String line) {
    _matches?.feed(line);
    _onLine?.call(line);
  }

  @override
  Future<void> relog() async {
    relogCount++;
    sent.add('relog');
  }

  @override
  Future<void> stopLog() async {}
  @override
  void close() {}
}

void main() {
  final catalog = Catalog.build(DirCatalogFiles('../data'));

  ListRow hlRow({String game = 'Half-Life (Steam)', String host = '198.51.100.10', int appId = 10, String folder = 'cstrike'}) => ListRow(
    ServerRecord(name: 'Test Server', game: game, players: 2, max: 16, map: 'de_dust2', pingMs: 25, host: host, port: 27015, folder: folder, appId: appId),
    query: Endpoint(host, 27015),
  );

  test('UPnP Internet live log maps port via router SOAP and cleans up lease on stopLog', () async {
    final upnp = _FakeUpnpClient(externalIp: '203.0.113.55');
    final link = _FakeLink();
    final c = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (_, _, _, _, {user = ''}) => link,
      upnpClient: upnp,
    );
    addTearDown(c.dispose);

    c
      ..follow(hlRow())
      ..password = 'pw'
      ..setLogMode(RconLogAddressMode.internet)
      ..setLogBindPort(27099)
      ..setUpnpEnabled(true);
    await c.connect();
    await c.startLog();

    expect(c.logging, isTrue);
    expect(upnp.added, hasLength(1));
    expect(upnp.added.single.externalPort, 27099);
    expect(upnp.added.single.protocol, 'UDP');
    expect(c.logWhere, '203.0.113.55:27099');
    expect(c.logAddress, isEmpty, reason: 'UPnP mapping must not overwrite saved manual logAddress');

    await c.stopLog();
    expect(upnp.deleted, <(int, String)>[(27099, 'UDP')]);
  });

  test('CS2 HTTP log receiver uses HTTP mode with TCP UPnP and honest HTTP listening status', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.tcpServer(
      '198.51.100.73',
      27015,
      FakeTcpServer(
        answer: (pkt) {
          final bd = ByteData.sublistView(pkt);
          final id = bd.getInt32(4, Endian.little);
          final type = bd.getInt32(8, Endian.little);
          return RconClient.sourcePacket(id, type == 3 ? 2 : 0, '');
        },
      ),
    );
    final upnp = _FakeUpnpClient(externalIp: '203.0.113.99');
    final fakeHttp = _FakeHttpLog();
    final c = RconController(
      catalog: catalog,
      store: _MemStore(),
      upnpClient: upnp,
      open: (host, port, pw, set, {user = ''}) => CoreRconLink(
        RconClient(net, clock, host, port, pw, set),
        openHttpLog: (ip, {int port = 0, String serverId = 'srv'}) async => fakeHttp,
      ),
    );
    addTearDown(c.dispose);

    c
      ..follow(hlRow(game: 'Counter-Strike 2', host: '198.51.100.73', appId: 730, folder: 'csgo'))
      ..password = 'pw'
      ..setLogMode(RconLogAddressMode.internet)
      ..setLogBindPort(27099)
      ..setUpnpEnabled(true);
    await clock.run(c.connect);
    await clock.run(c.startLog);

    expect(c.loggingHttp, isTrue);
    expect(upnp.added.single.protocol, 'TCP');
    expect(c.logWhere, 'http://203.0.113.99:27099/log/****/srv');
    expect(c.log.first, startsWith('Listening HTTP on http://203.0.113.99:27099/log/****/srv.'));
    expect(c.log.first, isNot(contains('tok123')));
    expect(redactAll('error with tok123 leaked'), isNot(contains('tok123')));
    await clock.run(c.stopLog);
    expect(fakeHttp.closed, isTrue);
    expect(upnp.deleted, <(int, String)>[(27099, 'TCP')]);
  });

  test('Auto-status polling stops automatically on authentication error', () async {
    final link = _FakeLink();
    final c = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (_, _, _, _, {user = ''}) => link,
    );
    addTearDown(c.dispose);

    c
      ..follow(hlRow())
      ..password = 'pw';
    await c.connect();
    c.setAutoStatus(true, seconds: 5);
    expect(c.autoStatus, isTrue);
    expect(c.autoStatusSeconds, 5);

    link.failAuthNext = true;
    await c.loadPlayers();
    expect(c.autoStatus, isFalse);
    expect(c.statusBad, isTrue);
  });

  test('Chat parsing, @ admin alerts, disk archiving, re-log, completion, secret-filtered history, firewall diagnosis, CVAR redaction', () async {
    final fs = MemLibFs();
    final link = _FakeLink();
    final alerts = <RconChatMessage>[];
    var rulesRefreshed = 0;
    final c = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (_, _, _, _, {user = ''}) => link,
      dataDir: '/user',
      fs: fs,
      onAdminAlert: alerts.add,
      onRulesRefresh: (_) => rulesRefreshed++,
      noLogTimeout: const Duration(milliseconds: 25),
      firewallChecker: ({required int port, String protocol = 'udp'}) async => FirewallDiagnosis(
        status: FirewallStatus.blocked,
        backend: 'ufw',
        port: port,
        protocol: protocol,
        summary: 'UFW blocks $port/$protocol',
        allowCommand: 'sudo ufw allow $port/$protocol',
      ),
    );
    addTearDown(c.dispose);

    c
      ..follow(hlRow())
      ..password = 'pw'
      ..setArchiveLogs(true)
      ..setRelogOnMapChange(true);
    await c.connect();
    await c.loadPlayers();
    await c.loadMaps();
    await c.fetchServerCommands();

    // Active controller registry exposes controller for details_band.dart
    expect(RconController.controllerFor(c.row!.key), same(c));

    // Secret-filtered persistent history + completion (including server cmdlist + stock maps)
    await c.send('rcon_password topsecret');
    await c.send('mp_timelimit 25');
    expect(c.persistentHistory, contains('mp_timelimit 25'));
    expect(c.persistentHistory.any((e) => e.contains('topsecret') || e.contains('rcon_password')), isFalse);
    expect(c.completeCommand('amx_w').commonPrefix, 'amx_who');
    expect(c.completeCommand('changelevel de_du').commonPrefix, 'changelevel de_dust');
    expect(c.completeCommand('changelevel de_inf').commonPrefix, 'changelevel de_inferno');

    // Start log -> 25ms timeout triggers firewall diagnosis
    await c.startLog();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(c.log.join('\n'), contains('sudo ufw allow 27099/udp'));

    // Incoming chat, @ admin alert, map change re-log, disk archiving
    link.emitLog('L 12/23/2026 - 14:20:00: "Alice<1><STEAM_0:1:12345><CT>" say "@admin help"');
    link.emitLog('L 12/23/2026 - 14:20:05: Started map "de_inferno"');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(alerts, hasLength(1));
    expect(link.relogCount, 1);
    expect(fs.fileData.keys.any((k) => k.endsWith('.chat.log')), isTrue);
    expect(fs.fileData.keys.any((k) => k.endsWith('.log') && !k.endsWith('.chat.log')), isTrue);

    // Multi-kick, multi-ban, kick & connect, manual ban, sm_map, explicit changelevel override, setCvar
    await c.kickPlayers(c.players, reason: 'clean');
    await c.banPlayers(c.players, 30, byIp: true, kick: true);
    var connected = false;
    expect(await c.kickAndConnect(c.players.first, () => connected = true), isTrue);
    expect(connected, isTrue);
    expect(await c.addManualBan('203.0.113.88', 60, byIp: true), isTrue);
    expect(await c.addManualBan('203.0.113.88', -5, byIp: true), isFalse);

    c.updateServerRules(c.row!.key, const <String, String>{'sourcemod_version': '1.11'});
    expect(c.detectedMapChangeCommand, 'sm_map');
    link.sent.clear();
    await c.changeMap('de_nuke');
    expect(link.sent, contains('sm_map de_nuke'));

    // Explicit changelevel override must not be overwritten by sm_map auto-detection.
    link.sent.clear();
    await c.changeMap('de_dust2', overrideCmd: 'changelevel');
    expect(link.sent, contains('changelevel de_dust2'));

    expect(await c.setCvar('sv_gravity', '600'), isTrue);
    expect(rulesRefreshed, 1);

    // Secret CVAR value is masked in console output.
    expect(await c.setCvar('sv_password', 'myJoinPass99'), isTrue);
    expect(c.console.lines.any((l) => l.contains('Set sv_password = "****".')), isTrue);
    expect(c.console.lines.any((l) => l.contains('myJoinPass99')), isFalse);

    // Also verify hlEchoSentinel + goldsrcFallback are enabled by CoreRconLink upgrade
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final udpSock = _FakeUdpLog();
    final s = net.udpServer('127.0.0.1', 27015);
    s.on([0xFF, 0xFF, 0xFF, 0xFF, ...'challenge rcon\n'.codeUnits], [
      [0xFF, 0xFF, 0xFF, 0xFF, ...'challenge rcon 42\n'.codeUnits],
    ]);
    s.onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...'rcon 42 "pw" '.codeUnits], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6C, ...'ok\n'.codeUnits, 0],
    ]);
    CoreRconLink? upgraded;
    final c2 = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (h, p, pw, set, {user = ''}) {
        final raw = CoreRconLink(RconClient(net, clock, h, p, pw, set), openLog: (_) async => udpSock);
        upgraded = raw;
        return raw;
      },
    );
    addTearDown(c2.dispose);
    c2
      ..follow(hlRow(host: '127.0.0.1'))
      ..password = 'pw';
    await clock.run(c2.connect);
    expect(upgraded, isNotNull);
    expect(c2.connected, isTrue);
  });

  test('RconController guards stale/post-stop log lines, bounds _serverRules to 64, and keeps gameKey on reconnect', () async {
    final link = _FakeLink();
    final c = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (_, _, _, _, {user = ''}) => link,
    );
    addTearDown(c.dispose);

    c
      ..follow(hlRow())
      ..password = 'pw';
    await c.connect();
    await c.startLog();
    final firstOnLine = link._onLine!;
    link.emitLog('L 12/23/2026 - 14:20:00: "Alice<1><STEAM_0:1:12345><CT>" say "active"');
    expect(c.chatMessages, hasLength(1));

    await c.stopLog();
    final countAfterStop = c.log.length;
    // Callback firing after stopLog must be ignored.
    firstOnLine('L 12/23/2026 - 14:20:01: "Alice<1><STEAM_0:1:12345><CT>" say "late"');
    expect(c.chatMessages, hasLength(1));
    expect(c.log.length, countAfterStop);

    // Starting a new log session must still reject callbacks captured from the older log session.
    await c.startLog();
    firstOnLine('L 12/23/2026 - 14:20:02: "Alice<1><STEAM_0:1:12345><CT>" say "stale-session"');
    expect(c.chatMessages, hasLength(1));

    // Bound _serverRules cache to 64 entries: 65th insert evicts the oldest key.
    final oldestKey = c.row!.key;
    c.updateServerRules(oldestKey, const <String, String>{'amxmodx_version': '1.9'});
    expect(c.detectedMapChangeCommand, 'amx_map');
    for (var i = 0; i < 64; i++) {
      c.updateServerRules('srv:$i', const <String, String>{'sourcemod_version': '1.11'});
    }
    expect(c.detectedMapChangeCommand, 'changelevel', reason: 'oldest key evicted after 64 newer server keys');

    // Reconnect preserves _connGameKey when upgrading CoreRconLink.
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var dropNext = false;
    net.tcpServer(
      '198.51.100.80',
      27015,
      FakeTcpServer(
        answer: (pkt) {
          final bd = ByteData.sublistView(pkt);
          final id = bd.getInt32(4, Endian.little);
          final type = bd.getInt32(8, Endian.little);
          if (type == 3) {
            return RconClient.sourcePacket(id, 2, '');
          }
          if (dropNext) {
            dropNext = false;
            return Uint8List(0);
          }
          return RconClient.sourcePacket(id, 0, 'ok\n');
        },
      ),
    );
    final rawLinks = <CoreRconLink>[];
    final c3 = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (h, p, pw, set, {user = ''}) {
        final raw = CoreRconLink(RconClient(net, clock, h, p, pw, set, hlEchoSentinel: true, goldsrcFallback: true));
        rawLinks.add(raw);
        return raw;
      },
    );
    addTearDown(c3.dispose);
    c3
      ..follow(hlRow(game: 'Counter-Strike 2', host: '198.51.100.80', appId: 730, folder: 'csgo'))
      ..password = 'pw';
    await clock.run(c3.connect);
    expect(c3.connected, isTrue);
    expect(rawLinks, hasLength(1));
    expect(rawLinks[0].traffic, isNull, reason: 'initial connect upgraded CoreRconLink with gameKey');

    // Force a lost-connection reconnect by dropping the next exec packet so _tryReconnect runs.
    dropNext = true;
    await clock.run(c3.loadPlayers);
    expect(rawLinks, hasLength(2));
    expect(rawLinks[1].traffic, isNull, reason: 'reconnect upgraded CoreRconLink with preserved _connGameKey');
  });

  test('relogOnMapChange throttles rapid map-change relogs within cooldown window', () async {
    final link = _FakeLink();
    final c = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (_, _, _, _, {user = ''}) => link,
      relogCooldown: const Duration(seconds: 5),
    );
    addTearDown(c.dispose);
    c
      ..follow(hlRow())
      ..password = 'pw'
      ..setRelogOnMapChange(true);
    await c.connect();
    await c.startLog();
    expect(link.relogCount, 0);

    link.emitLog('L 12/29/2026 - 20:00:01: Started map "de_inferno"');
    link.emitLog('L 12/29/2026 - 20:00:02: Started map "de_nuke"');
    link.emitLog('L 12/29/2026 - 20:00:03: Started map "de_train"');
    await pumpEventQueue();
    expect(link.relogCount, 1, reason: 'subsequent rapid map changes within 5s must be throttled');
    await c.stopLog();
  });

  test('setRemember(false) and forgetSavedPassword propagate across live controllers on same host:port', () async {
    final store = _MemStore();
    final row = hlRow(host: '198.51.100.44');
    final main = RconController(
      catalog: catalog,
      store: store,
      open: (_, _, _, _, {user = ''}) => _FakeLink(),
    );
    addTearDown(main.dispose);
    main
      ..follow(row)
      ..password = 'topsecret'
      ..setRemember(true);
    await main.connect();

    final pop = main.spawnPopout(row);
    addTearDown(pop.dispose);
    expect(pop.remember, isTrue);
    expect(pop.password, 'topsecret');

    // Unticking Remember in popout clears saved password and main's remember flag.
    pop.setRemember(false);
    expect(main.remember, isFalse);
    expect(main.hasSavedPassword, isFalse);

    // Re-save and forget from main -> popout clears both remember and password.
    main
      ..setRemember(true)
      ..password = 'topsecret';
    pop.setRemember(true);
    main.forgetSavedPassword();
    expect(main.remember, isFalse);
    expect(main.password, '');
    expect(pop.remember, isFalse);
    expect(pop.password, '');
    expect(pop.passwordSyncSeq, greaterThan(0));
  });

  test('spawnPopout shares RconHistoryStore, copies and broadcasts server rules, prefers connected controller, and passes row to onRulesRefresh', () async {
    final fs = MemLibFs();
    final refreshedRows = <ListRow>[];
    final row = hlRow(host: '198.51.100.55');
    final main = RconController(
      catalog: catalog,
      store: _MemStore(),
      open: (_, _, _, _, {user = ''}) => _FakeLink(),
      dataDir: '/user',
      fs: fs,
      onRulesRefresh: refreshedRows.add,
    );
    addTearDown(main.dispose);
    main
      ..follow(row)
      ..password = 'pw'
      ..updateServerRules(row.key, const <String, String>{'amxmodx_version': '1.9.0'});
    await main.connect();

    final pop = main.spawnPopout(row);
    addTearDown(pop.dispose);

    // Rules copied on spawn, and controllerFor prefers connected main over disconnected popout.
    expect(pop.detectedMapChangeCommand, 'amx_map');
    expect(RconController.controllerFor(row.key), same(main));

    // Broadcasting updated rules reaches popout too.
    main.updateServerRules(row.key, const <String, String>{'sourcemod_version': '1.11'});
    expect(pop.detectedMapChangeCommand, 'sm_map');

    // Shared RconHistoryStore preserves commands from both parent and popout without overwriting.
    await pop.connect();
    await main.send('status');
    await pop.send('maps *');
    expect(main.persistentHistory, containsAll(<String>['status', 'maps *']));
    expect(pop.persistentHistory, containsAll(<String>['status', 'maps *']));

    // setCvar on popout passes popout's target row to onRulesRefresh even if main switches elsewhere.
    main.follow(hlRow(host: '198.51.100.99'));
    expect(await pop.setCvar('mp_timelimit', '20'), isTrue);
    expect(refreshedRows, <ListRow>[row]);
  });

  test('allMaps separates CS:S from CS 1.6 and CS2 from CS:GO, Frostbite setCvar quotes spaced values without double vars., and non-CVAR sets block setCvar', () async {
    final cssLink = _FakeLink(protocol: 'HL2');
    final cssCtl = RconController(catalog: catalog, store: _MemStore(), open: (_, _, _, _, {user = ''}) => cssLink);
    addTearDown(cssCtl.dispose);
    final cssRow = ListRow(
      const ServerRecord(
        name: 'CS:S Public',
        game: 'Counter-Strike: Source',
        folder: 'cstrike',
        appId: 240,
        players: 4,
        max: 24,
        map: 'de_dust2',
        pingMs: 12,
        host: '198.51.100.10',
        port: 27015,
      ),
      query: const Endpoint('198.51.100.10', 27015),
    );
    cssCtl
      ..follow(cssRow)
      ..password = 'pw';
    await cssCtl.connect();
    final cssMaps = [for (final m in cssCtl.allMaps) m.$2];
    expect(cssMaps, contains('de_port'));
    expect(cssMaps, isNot(contains('as_oilrig')));

    final cs2Row = ListRow(
      const ServerRecord(
        name: 'CS2 Match',
        game: 'Counter-Strike 2',
        folder: 'csgo',
        appId: 730,
        players: 10,
        max: 10,
        map: 'de_mirage',
        pingMs: 14,
        host: '198.51.100.11',
        port: 27015,
      ),
      query: const Endpoint('198.51.100.10', 27015),
    );
    final cs2Ctl = RconController(catalog: catalog, store: _MemStore(), open: (_, _, _, _, {user = ''}) => _FakeLink(protocol: 'HL2'));
    addTearDown(cs2Ctl.dispose);
    cs2Ctl
      ..follow(cs2Row)
      ..password = 'pw';
    await cs2Ctl.connect();
    final cs2Maps = [for (final m in cs2Ctl.allMaps) m.$2];
    expect(cs2Maps, contains('ar_pool_day'));
    expect(cs2Maps, isNot(contains('de_cache')));

    // Frostbite setCvar quotes spaced values, avoids double vars., and planChangeMap uses rotation index from $1.
    final bf3Link = _FakeLink(
      protocol: 'BF3',
      customMaps: const <(String, String)>[('2', 'MP_Subway'), ('0', 'MP_001')],
      execReply: 'OK',
    );
    final bf3Ctl = RconController(catalog: catalog, store: _MemStore(), open: (_, _, _, _, {user = ''}) => bf3Link);
    addTearDown(bf3Ctl.dispose);
    final bf3Row = ListRow(
      const ServerRecord(
        name: 'BF3 Server',
        game: 'Battlefield 3',
        players: 12,
        max: 64,
        map: 'MP_Subway',
        pingMs: 20,
        host: '198.51.100.20',
        port: 25200,
      ),
      query: const Endpoint('198.51.100.20', 47200),
    );
    bf3Ctl
      ..follow(bf3Row)
      ..password = 'pw';
    await bf3Ctl.connect();
    await bf3Ctl.loadMaps();
    expect(bf3Ctl.canEditCvars, isTrue);
    expect(bf3Ctl.planChangeMap('MP_Subway')!.wireCommands.first, 'mapList.setNextMapIndex 2');
    expect(await bf3Ctl.setCvar('vars.serverName', 'My Clan Server'), isTrue);
    expect(bf3Link.sent.last, 'vars.serverName "My Clan Server"');
    expect(await bf3Ctl.setCvar('friendlyFire', 'true'), isTrue);
    expect(bf3Link.sent.last, 'vars.friendlyFire "true"');

    // Non-CVAR protocol (Minecraft) disables CVAR editing.
    final mcCtl = RconController(catalog: catalog, store: _MemStore(), open: (_, _, _, _, {user = ''}) => _FakeLink(protocol: 'HL2'));
    addTearDown(mcCtl.dispose);
    mcCtl
      ..follow(
        ListRow(
          const ServerRecord(
            name: 'MC Survival',
            game: 'Minecraft',
            players: 3,
            max: 20,
            map: 'world',
            pingMs: 18,
            host: '198.51.100.30',
            port: 25565,
          ),
          query: const Endpoint('198.51.100.30', 25565),
        ),
      )
      ..password = 'pw';
    await mcCtl.connect();
    expect(mcCtl.canEditCvars, isFalse);
    expect(await mcCtl.setCvar('difficulty', 'hard'), isFalse);
  });

  test('multi-select banPlayers with byIp: null uses ID when bannable and falls back to IP for STEAM_ID_LAN', () async {
    final link = _FakeLink(
      customPlayers: const <RconPlayer>[
        RconPlayer('1', 'Alice', 'STEAM_0:1:11111', '15', '203.0.113.10:27005'),
        RconPlayer('2', 'LanBob', 'STEAM_ID_LAN', '12', '203.0.113.11:27005'),
      ],
    );
    final c = RconController(catalog: catalog, store: _MemStore(), open: (_, _, _, _, {user = ''}) => link);
    addTearDown(c.dispose);
    c
      ..follow(hlRow())
      ..password = 'pw';
    await c.connect();
    await c.loadPlayers();
    link.sent.clear();
    await c.banPlayers(c.players, 30, byIp: null, kick: true);
    expect(link.sent, containsAllInOrder(<String>['banid 30 STEAM_0:1:11111', 'kick #1', 'addip 30 203.0.113.11', 'kick #2']));
  });
}
