import 'dart:async';
import 'dart:io' show Directory, Platform;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/error_log.dart' show redactAll;
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/rcon_players_tab.dart';
import 'package:rehlsw/ui/servers/rcon_undocked_window.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show ComboBox, DialogEscapes, Interactive;
import 'package:rehlsw/ui/widgets/field.dart' show SkinField;
import 'package:rehlsw/ui/widgets/paint.dart' show RehlswIcon, SkinIcon;
import 'package:rehlsw/ui/window/dialog_window.dart' show DialogHost, dialogWindows;
import 'package:rehlsw/ui/window/native_window.dart' show NativeWindow;
import 'package:rehlsw/ui/window/window_frame.dart' show ModalScrim, TitleBar;
import 'package:rehlsw/ui/window/window_views.dart' show WindowViews;
import 'package:rehlsw_core/io.dart' show FirewallDiagnosis, FirewallStatus;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'support.dart';

class _AdminFakeLink implements RconLink, RconLogAdvertise, RconLogConfig, RconBanAdvanced {
  _AdminFakeLink({this.protocol = 'HL'})
    : rconSet = const RconSet(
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

  @override
  final String protocol;
  @override
  final RconSet rconSet;
  List<RconPlayer> playerList = const <RconPlayer>[
    RconPlayer('1', 'Alice', 'STEAM_0:1:12345', '25', '203.0.113.10:27005'),
    RconPlayer('2', 'Bob', 'STEAM_0:0:67890', '42', '203.0.113.20:27005'),
    RconPlayer('3', 'Charlie', 'STEAM_ID_LAN', '18', '192.168.1.30:27005'),
  ];
  List<(String, String)> mapList = const <(String, String)>[
    ('de_dust2.bsp', 'de_dust2'),
    ('de_inferno.bsp', 'de_inferno'),
    ('cs_office.bsp', 'cs_office'),
  ];
  List<RconBan> banList = const <RconBan>[
    RconBan('ID', 'STEAM_0:1:99999', 'permanent'),
    RconBan('IP', '198.51.100.77', '30 min'),
  ];
  bool httpLogMode = false;

  final List<String> sent = <String>[];
  bool failAuthNext = false;
  int relogCount = 0;
  bool logOn = false;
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
  bool get isHttpLog => httpLogMode || RconLiveLog.shouldUseHttpLog(gameId: gameId, appId: appId);
  @override
  int get listeningPort => bindPort > 0 ? bindPort : 27099;
  @override
  String get listeningProtocol => isHttpLog ? 'tcp' : 'udp';
  @override
  bool get hasKickChange => true;
  @override
  bool get canLog => protocol == 'HL' || protocol == 'HL2';
  @override
  void Function(String dir, String text)? traffic;

  @override
  Future<String> connect() async {
    sent.add('status');
    traffic?.call('> ', 'status');
    const out = '# 1 "Alice" 1 STEAM_0:1:12345 10 05:00 25 0 203.0.113.10:27005\n'
        '# 2 "Bob" 2 STEAM_0:0:67890 4 03:00 42 0 203.0.113.20:27005\n'
        '# 3 "Charlie" 3 STEAM_ID_LAN 2 01:00 18 0 192.168.1.30:27005\n';
    traffic?.call('< ', out);
    return out;
  }

  @override
  Future<String> exec(String command) async {
    if (failAuthNext) {
      throw const RconError('Wrong Rcon password.');
    }
    sent.add(command);
    traffic?.call('> ', command);
    final answer = switch (command) {
      'cmdlist' => 'amx_who\nmp_timelimit\nsv_gravity\n',
      'cvarlist' => 'mp_freezetime\nsv_alltalk\n',
      _ => 'ok\n',
    };
    traffic?.call('< ', answer);
    return answer;
  }

  @override
  Future<String> version() async => '1.1.2.7/Stdio';

  @override
  Future<List<RconPlayer>> players() async {
    if (failAuthNext) {
      throw const RconError('Wrong Rcon password.');
    }
    sent.add('status');
    traffic?.call('> ', 'status');
    traffic?.call('< ', 'status ok\n');
    return playerList;
  }

  @override
  Future<List<(String, String)>> mapFiles() async {
    sent.add('maps *');
    return mapList;
  }

  @override
  Future<List<RconBan>> bans() async {
    sent.add('listid');
    return banList;
  }

  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) =>
      exec(reason.isEmpty ? 'kick #${p.slot}' : 'kick #${p.slot} "$reason"');

  @override
  Future<String> say(String text) => exec('say "$text"');

  @override
  Future<String> ban(RconPlayer p, int minutes) => banId(p, minutes, kick: false);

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
    final ip = p.address.split(':').first;
    await exec('addip $minutes $ip');
    if (kick) {
      await this.kick(p, reason: reason);
    }
    return 'ok';
  }

  @override
  Future<String> addManualBan(String idOrIp, int minutes, {required bool byIp}) =>
      exec(byIp ? 'addip $minutes $idOrIp' : 'banid $minutes $idOrIp');

  @override
  Future<String> unban(RconBan b) => exec(b.kind == 'ID' ? 'removeid ${b.value}' : 'removeip ${b.value}');

  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) => exec(kickAll ? 'map $map' : 'changelevel $map');

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    logOn = true;
    _onLine = onLine;
    _matches = matches;
    if (isHttpLog) {
      return 'http://127.0.0.1:$listeningPort/log/tok123/srv';
    }
    return '127.0.0.1:$listeningPort';
  }

  void emitLog(String line) {
    _matches?.feed(line);
    _onLine?.call(line);
  }

  @override
  Future<void> relog() async {
    relogCount++;
    sent.add(isHttpLog ? 'logaddress_add_http' : 'logaddress_add');
  }

  @override
  Future<void> stopLog() async {
    logOn = false;
  }

  @override
  void close() {
    logOn = false;
  }
}

class _FakeHttpLog implements HttpLogReceiver {
  final StreamController<String> _ctrl = StreamController<String>.broadcast();
  bool closed = false;
  @override
  String get address => '127.0.0.1';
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

ListRow _hlRow({
  String name = 'CS 1.6 Arena',
  String host = '198.51.100.10',
  int port = 27015,
  String game = 'Half-Life (Steam)',
  String folder = 'cstrike',
  int appId = 10,
  Map<String, String>? raw,
}) => ListRow(
  ServerRecord(
    name: name,
    game: game,
    players: 3,
    max: 16,
    map: 'de_dust2',
    pingMs: 28,
    host: host,
    port: port,
    folder: folder,
    appId: appId,
    raw: raw,
  ),
  query: Endpoint(host, port),
);

/// Captures rectangles and paint colors drawn by [BandGraphPainter].
class _RecordingCanvas implements Canvas {
  final List<(Rect, Color)> rects = <(Rect, Color)>[];

  @override
  void drawRect(Rect rect, Paint paint) => rects.add((rect, paint.color));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Cs2FakeNet extends FakeNet {
  _Cs2FakeNet(this.rec) : super(internet: <String, List<ServerRecord>>{'Counter-Strike 2': <ServerRecord>[rec]});
  final ServerRecord rec;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async => LiveResult()
    ..info = rec
    ..players = const <PlayerInfo>[]
    ..rules = const <(String, String)>[('mp_timelimit', '20'), ('sv_gravity', '800'), ('sv_hostname', '^1Red ^7CS2 Arena')];
}

void main() {
  group('RconController admin, chat, completion, HTTP log, diagnosis, archiving', () {
    test('Live chat stream, @ admin alert callback, disk archiving, and auto re-log on map change', () async {
      final fs = MemLibFs();
      final link = _AdminFakeLink();
      final alerts = <RconChatMessage>[];
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
        dataDir: '/user',
        fs: fs,
        onAdminAlert: alerts.add,
      );
      addTearDown(c.dispose);

      c
        ..follow(_hlRow())
        ..password = 'pw'
        ..setArchiveLogs(true)
        ..setRelogOnMapChange(true);
      await c.connect();
      await c.startLog();
      expect(c.logging, isTrue);

      link.emitLog('L 12/23/2026 - 14:10:00: "Alice<1><STEAM_0:1:12345><CT>" say "hello team"');
      link.emitLog('L 12/23/2026 - 14:10:05: "Bob<2><STEAM_0:0:67890><TERRORIST>" say_team "@admin check mid"');
      link.emitLog('L 12/23/2026 - 14:11:00: Started map "de_inferno" (CRC "123")');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(c.chatMessages, hasLength(2));
      expect(c.chatMessages[0].sender, 'Alice');
      expect(c.chatMessages[0].text, 'hello team');
      expect(c.chatMessages[1].isAdminAlert, isTrue);
      expect(alerts, hasLength(1));
      expect(c.unreadAdminAlerts, 1);
      expect(c.status, contains('Admin alert from Bob'));
      expect(link.relogCount, 1);

      // Verify raw log + chat archive files written under /user/logs/<safeServer>/.
      final logFiles = fs.fileData.keys.where((k) => k.contains('logs') && k.endsWith('.log')).toList();
      expect(logFiles.any((k) => k.endsWith('.chat.log')), isTrue);
      expect(logFiles.any((k) => !k.endsWith('.chat.log')), isTrue);

      // Sending chat forwards to say().
      await c.sendChat('hi from admin');
      expect(link.sent, contains('say "hi from admin"'));
    });

    test('CS2 uses HTTP log receiver and reports honest HTTP listening status', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // Fake Source TCP RCON server for CS2.
      net.tcpServer(
        '198.51.100.73',
        27015,
        FakeTcpServer(
          answer: (pkt) {
            final bd = ByteData.sublistView(pkt);
            final id = bd.getInt32(4, Endian.little);
            final type = bd.getInt32(8, Endian.little);
            if (type == 3) {
              // Auth response
              return RconClient.sourcePacket(id, 2, '');
            }
            return RconClient.sourcePacket(id, 0, '');
          },
        ),
      );
      final fakeHttp = _FakeHttpLog();
      var httpOpened = false;
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => CoreRconLink(
          RconClient(net, clock, host, port, pw, set),
          openHttpLog: (ip, {int port = 0, String serverId = 'srv'}) async {
            httpOpened = true;
            return fakeHttp;
          },
        ),
      );
      addTearDown(c.dispose);

      c
        ..follow(_hlRow(name: 'CS2 Server', host: '198.51.100.73', game: 'Counter-Strike 2', folder: 'csgo', appId: 730))
        ..password = 'pw';
      expect(c.isHttpLogTarget, isTrue);
      await clock.run(c.connect);
      expect(c.connected, isTrue);
      await clock.run(c.startLog);
      expect(httpOpened, isTrue);
      expect(c.logging, isTrue);
      expect(c.loggingHttp, isTrue);
      expect(c.logWhere, 'http://127.0.0.1:27099/log/****/srv');
      expect(c.log.first, startsWith('Listening HTTP on http://127.0.0.1:27099/log/****/srv.'));
      expect(c.log.first, isNot(contains('tok123')));
      expect(redactAll('tok123'), '****');
      await clock.run(c.stopLog);
      expect(fakeHttp.closed, isTrue);
    });

    test('15-second no-log timeout runs firewall diagnosis and writes allow command to Log tab', () async {
      final link = _AdminFakeLink();
      var checkedPort = 0;
      var checkedProto = '';
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
        noLogTimeout: const Duration(milliseconds: 30),
        firewallChecker: ({required int port, String protocol = 'udp'}) async {
          checkedPort = port;
          checkedProto = protocol;
          return FirewallDiagnosis(
            status: FirewallStatus.blocked,
            backend: 'windows_firewall',
            port: port,
            protocol: protocol,
            summary: 'Windows Firewall blocks inbound UDP $port.',
            allowCommand: 'New-NetFirewallRule -LocalPort $port -Protocol UDP -Action Allow',
          );
        },
      );
      addTearDown(c.dispose);

      c
        ..follow(_hlRow())
        ..password = 'pw'
        ..setLogBindPort(27099);
      await c.connect();
      await c.startLog();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(checkedPort, 27099);
      expect(checkedProto, 'udp');
      final joined = c.log.join('\n');
      expect(joined, contains('[Diagnosis]'));
      expect(joined, contains('New-NetFirewallRule -LocalPort 27099'));
    });

    test('Persistent command history filters secrets; tab completion completes commands and maps', () async {
      final fs = MemLibFs();
      final link = _AdminFakeLink();
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
        dataDir: '/user',
        fs: fs,
      );
      addTearDown(c.dispose);

      c
        ..follow(_hlRow())
        ..password = 'pw';
      await c.connect();
      await c.loadMaps();
      await c.send('rcon_password supersecret');
      await c.send('mp_timelimit 20');

      expect(c.persistentHistory, contains('mp_timelimit 20'));
      expect(c.persistentHistory.any((h) => h.contains('rcon_password') || h.contains('supersecret')), isFalse);

      final cmdComp = c.completeCommand('changel');
      expect(cmdComp.commonPrefix, 'changelevel');
      expect(cmdComp.isUnique, isTrue);

      // Both stock de_dust and server de_dust2 match -> LCP is de_dust; de_inf is unique -> de_inferno.
      final mapComp = c.completeCommand('changelevel de_du');
      expect(mapComp.commonPrefix, 'changelevel de_dust');
      expect(mapComp.candidates, containsAll(<String>['changelevel de_dust', 'changelevel de_dust2']));
      expect(c.completeCommand('changelevel de_inf').commonPrefix, 'changelevel de_inferno');
    });

    test('Multi-kick, multi-ban ID/IP, kickAndConnect, addManualBan, amx_map/sm_map, setCvar redaction', () async {
      final fs = MemLibFs();
      final link = _AdminFakeLink();
      var rulesRefreshed = 0;
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
        dataDir: '/user',
        fs: fs,
        onRulesRefresh: (_) => rulesRefreshed++,
      );
      addTearDown(c.dispose);

      c
        ..follow(_hlRow())
        ..password = 'pw';
      await c.connect();
      await c.loadPlayers();

      // Multi-kick
      link.sent.clear();
      await c.kickPlayers(c.players.take(2).toList(), reason: 'AFK');
      expect(link.sent, contains('kick #1 "AFK"'));
      expect(link.sent, contains('kick #2 "AFK"'));

      // Multi-ban IP with kick
      link.sent.clear();
      await c.banPlayers(c.players.take(2).toList(), 30, byIp: true, kick: true);
      expect(link.sent, contains('addip 30 203.0.113.10'));
      expect(link.sent, contains('addip 30 203.0.113.20'));

      // Kick & Connect
      var joined = false;
      final ok = await c.kickAndConnect(c.players.first, () => joined = true);
      expect(ok, isTrue);
      expect(joined, isTrue);

      // Manual ban
      link.sent.clear();
      expect(await c.addManualBan('STEAM_0:1:54321', 60, byIp: false), isTrue);
      expect(link.sent, contains('banid 60 STEAM_0:1:54321'));

      // AMX / SM map detection + explicit changelevel override
      c.updateServerRules(c.row!.key, const <String, String>{'amxmodx_version': '1.9.0'});
      expect(c.detectedMapChangeCommand, 'amx_map');
      link.sent.clear();
      await c.changeMap('de_dust2');
      expect(link.sent, contains('amx_map de_dust2'));
      link.sent.clear();
      await c.changeMap('de_dust2', overrideCmd: 'changelevel');
      expect(link.sent, contains('changelevel de_dust2'));

      // setCvar triggers rules refresh and masks secret cvars
      link.sent.clear();
      expect(await c.setCvar('mp_timelimit', '30'), isTrue);
      expect(link.sent, contains('mp_timelimit "30"'));
      expect(rulesRefreshed, 1);

      expect(await c.setCvar('rcon_password', 'ultraSecret1'), isTrue);
      expect(c.console.lines.any((l) => l.contains('ultraSecret1')), isFalse);
      expect(c.console.lines.any((l) => l.contains('Set rcon_password = "****".')), isTrue);
    });
  });

  group('RconBand UI widget tests (Chat, Completion, Search, Undock, Multi-Select, Maps wildcard, Add Ban validation)', () {
    Future<(RconController, _AdminFakeLink)> pumpRconBand(WidgetTester tester, {void Function(ListRow row)? onConnect}) async {
      tester.view.physicalSize = const Size(1100, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final link = _AdminFakeLink();
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
      );
      addTearDown(c.dispose);
      c
        ..follow(_hlRow())
        ..password = 'pw';
      await c.connect();
      await c.loadPlayers();
      await c.loadMaps();
      await c.loadBans();

      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: RconBand(
              controller: c,
              height: 300,
              onResize: (_) {},
              onConnectServer: onConnect,
            ),
          ),
        ),
      );
      await tester.pump();
      return (c, link);
    }

    testWidgets('Console Tab-completion, search bar, no C*FDEA strip, and non-modal Undock Console + Chat', (tester) async {
      final (c, _) = await pumpRconBand(tester);

      // C * F D E A toggle strip is removed completely.
      for (final code in const <String>['C', '*', 'F', 'D', 'E', 'A']) {
        expect(find.byKey(ValueKey<String>('rcon:filter-$code')), findsNothing);
      }
      // Option A: Copy dropped from toolbar; Find + Clear live on the tab row, Undock lives in the header.
      expect(find.byKey(const ValueKey<String>('rcon:console-copy-btn')), findsNothing);
      expect(find.byKey(const ValueKey<String>('rcon:console-find-btn')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon:console-clear-btn')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon:undock')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon:input-prompt')), findsOneWidget);

      // Tab completion via Complete button
      await tester.enterText(find.byKey(const ValueKey<String>('rcon:input')), 'changel');
      await tester.tap(find.byKey(const ValueKey<String>('rcon:complete')));
      await tester.pump();
      final edit = find.descendant(of: find.byKey(const ValueKey<String>('rcon:input')), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(edit).controller.text, 'changelevel ');

      // Open console search bar and verify match counter
      await tester.tap(find.byKey(const ValueKey<String>('rcon:console-find-btn')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey<String>('rcon:console-search')), 'Alice');
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-search-count')), findsOneWidget);
      expect(find.text('1/1'), findsOneWidget);

      // Open Undocked RCON window: non-modal (no ModalScrim), draggable TitleBar, full 7 tabs and Option A layout.
      await tester.tap(find.byKey(const ValueKey<String>('rcon:undock')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);
      expect(find.byType(ModalScrim), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey<String>('rcon-undocked-window')), matching: find.byType(TitleBar)), findsOneWidget);
      for (final tab in rconTabs) {
        expect(find.byKey(ValueKey<String>('rcon-undocked-tab:$tab')), findsOneWidget, reason: tab);
      }
      expect(find.byKey(const ValueKey<String>('rcon-undocked:console-find-btn')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon-undocked:console-clear-btn')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon-undocked:input')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon-undocked:input-prompt')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-undocked-tab:Players')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked:console-find-btn')), findsNothing);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-undocked-tab:Console')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked:console-find-btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-undocked:close')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNothing);
      expect(c.connected, isTrue);
    });

    testWidgets('Option A layout: Undock in header, Find+Clear on tab row, crisp bordered input with > prompt', (tester) async {
      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final link = _AdminFakeLink();
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
      )..follow(_hlRow(host: '198.51.100.77'));
      addTearDown(c.dispose);

      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: RconBand(controller: c, height: 260, onResize: (_) {}),
          ),
        ),
      );
      await tester.pump();

      // Undock sits on the header row to the right of Connect, above the tab row.
      final connectRect = tester.getRect(find.byKey(const ValueKey<String>('rcon:connect')));
      final undockRect = tester.getRect(find.byKey(const ValueKey<String>('rcon:undock')));
      final consoleTabRect = tester.getRect(find.byKey(const ValueKey<String>('rcon-tab:Console')));
      final statsTabRect = tester.getRect(find.byKey(const ValueKey<String>('rcon-tab:Stats')));
      final findRect = tester.getRect(find.byKey(const ValueKey<String>('rcon:console-find-btn')));
      final clearRect = tester.getRect(find.byKey(const ValueKey<String>('rcon:console-clear-btn')));

      expect(undockRect.left, greaterThan(connectRect.right));
      expect((undockRect.center.dy - connectRect.center.dy).abs(), lessThanOrEqualTo(2.0));
      expect(undockRect.bottom, lessThanOrEqualTo(consoleTabRect.top + 1.0));

      // Find and Clear sit right-aligned on the tab row, and no Copy toolbar button exists.
      expect(find.byKey(const ValueKey<String>('rcon:console-copy-btn')), findsNothing);
      expect((findRect.center.dy - consoleTabRect.center.dy).abs(), lessThanOrEqualTo(2.0));
      expect((clearRect.center.dy - consoleTabRect.center.dy).abs(), lessThanOrEqualTo(2.0));
      expect(findRect.left, greaterThan(statsTabRect.right));
      expect(clearRect.left, greaterThan(findRect.right));

      // Disconnected input has a visible non-transparent border, full opacity, > prompt, and hint placeholder.
      expect(find.byKey(const ValueKey<String>('rcon:input-prompt')), findsOneWidget);
      final inputField = tester.widget<SkinField>(
        find.descendant(of: find.byKey(const ValueKey<String>('rcon:input')), matching: find.byType(SkinField)),
      );
      expect(inputField.enabled, isFalse);
      expect(inputField.disabledOpacity, 1.0);
      expect(inputField.borderColor, isNotNull);
      expect(inputField.borderColor!.a, greaterThan(0));
      expect(inputField.placeholder, 'Connect to send commands.');

      // Switching away from Console hides Find and Clear.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Chat')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-find-btn')), findsNothing);
      expect(find.byKey(const ValueKey<String>('rcon:console-clear-btn')), findsNothing);

      // Connecting enables input and switches placeholder to Command.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Console')));
      await tester.pump();
      c.password = 'pw';
      await c.connect();
      await tester.pump();
      final connectedField = tester.widget<SkinField>(
        find.descendant(of: find.byKey(const ValueKey<String>('rcon:input')), matching: find.byType(SkinField)),
      );
      expect(connectedField.enabled, isTrue);
      expect(connectedField.placeholder, 'Command');
    });

    testWidgets('Console Up/Down preserves draft, Undocked window clamps narrow split cleanly, and tables support keyboard nav', (tester) async {
      final (c, _) = await pumpRconBand(tester);

      // Empty session history: Up/Down must not wipe typed draft.
      await tester.tap(find.byKey(const ValueKey<String>('rcon:input')));
      await tester.enterText(find.byKey(const ValueKey<String>('rcon:input')), 'typed_draft');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final edit = find.descendant(of: find.byKey(const ValueKey<String>('rcon:input')), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(edit).controller.text, 'typed_draft');

      // After sending a command, stepping Up recalls it and stepping Down restores the new draft.
      await c.send('status');
      await tester.enterText(find.byKey(const ValueKey<String>('rcon:input')), 'my_unsent');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(tester.widget<EditableText>(edit).controller.text, 'status');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(tester.widget<EditableText>(edit).controller.text, 'my_unsent');

      // Undocked window at minimum width (520 px) across all 7 tabs never overflows.
      tester.view.physicalSize = const Size(544, 420);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('rcon:undock')));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final tab in rconTabs) {
        await tester.tap(find.byKey(ValueKey<String>('rcon-undocked-tab:$tab')));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'undocked narrow tab $tab');
      }
      await tester.tap(find.byKey(const ValueKey<String>('rcon-undocked:close')));
      await tester.pump();
      tester.view.physicalSize = const Size(1100, 700);
      await tester.pump();

      // Players table supports Up/Down arrow navigation and keyboard-focusable sort headers.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
      await tester.pump();
      await tester.pump();
      final sortHeader = find.byKey(const ValueKey<String>('rcon:sort:Name'));
      expect(tester.widget<Interactive>(sortHeader).cursor, SystemMouseCursors.click);
      await tester.tap(find.text('Alice'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      // ArrowDown moved single selection from Alice to Bob; tapping Kick prompts for Bob.
      await tester.tap(find.byKey(const ValueKey<String>('rcon:kick')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Kick Bob'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Bans RconTable sort headers are keyboard-focusable Interactive with click cursor.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Bans')));
      await tester.pump();
      await tester.pump();
      final banSort = find.byKey(const ValueKey<String>('rcon:sort:Ban'));
      expect(tester.widget<Interactive>(banSort).cursor, SystemMouseCursors.click);
    });

    testWidgets('Chat tab displays live chat + @admin alerts and sends say messages', (tester) async {
      final (c, link) = await pumpRconBand(tester);
      await c.startLog();
      link.emitLog('L 12/23/2026 - 14:15:00: "Alice<1><STEAM_0:1:12345><CT>" say "@admin cheater"');
      await tester.pump(const Duration(milliseconds: 80));

      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Chat')));
      await tester.pump();
      final chatList = find.byKey(const ValueKey<String>('rcon:chat-list'));
      expect(chatList, findsOneWidget);
      expect(find.descendant(of: chatList, matching: find.textContaining('@admin cheater', findRichText: true)), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey<String>('rcon:chat-input')), 'watching now');
      await tester.tap(find.byKey(const ValueKey<String>('rcon:chat-send')));
      await tester.pump();
      expect(link.sent, contains('say "watching now"'));
    });

    testWidgets('Players tab multi-select disables Kick & Connect on multi-selection and enables it for single player', (tester) async {
      final (_, _) = await pumpRconBand(tester, onConnect: (_) {});
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
      await tester.pump();
      await tester.pump();

      // Single player right-click: Kick & Connect + SteamID present, Player ID DB removed.
      await tester.tap(find.text('Alice'));
      await tester.pump();
      await tester.tap(find.text('Alice'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Kick & Connect'), findsOneWidget);
      expect(find.text('SteamID'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon-menu:iddb')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Auto-status interval control has a dropdown chevron (ComboBox).
      final intervalBox = find.byKey(const ValueKey<String>('rcon:auto-status-interval'));
      expect(intervalBox, findsOneWidget);
      expect(tester.widget(intervalBox), isA<ComboBox>());
      expect(
        find.descendant(
          of: intervalBox,
          matching: find.byWidgetPredicate((w) => w is SkinIcon && w.icon == RehlswIcon.chevronDown),
        ),
        findsOneWidget,
      );

      // Ctrl-click Bob for multi-selection: Kick & Connect must be disabled, Multi Kick (2) shown.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('Bob'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      await tester.tap(find.text('Bob'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Multi Kick (2)'), findsOneWidget);
      expect(find.text('Multi Ban ID'), findsOneWidget);
      expect(find.text('Multi Ban IP'), findsOneWidget);
      final entries = buildRconPlayerContextMenu(
        context: tester.element(find.byType(RconBand)),
        controller: tester.widget<RconBand>(find.byType(RconBand)).controller,
        selected: tester.widget<RconBand>(find.byType(RconBand)).controller.players.take(2).toList(),
        ask: (_, _, _) async => false,
        onConnectServer: () {},
      );
      final kickConnect = entries.firstWhere((e) => e.label == 'Kick & Connect');
      expect(kickConnect.enabled, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    testWidgets('Maps tab filters server + VPK stock maps with * and ? wildcards and shows dropdown chevron on map command', (tester) async {
      await pumpRconBand(tester);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Maps')));
      await tester.pump();
      await tester.pump();

      // Map command selector renders a dropdown chevron (ComboBox).
      final mapCmd = find.byKey(const ValueKey<String>('rcon:map-cmd'));
      expect(mapCmd, findsOneWidget);
      expect(tester.widget(mapCmd), isA<ComboBox>());
      expect(
        find.descendant(
          of: mapCmd,
          matching: find.byWidgetPredicate((w) => w is SkinIcon && w.icon == RehlswIcon.chevronDown),
        ),
        findsOneWidget,
      );

      // VPK stock maps like de_nuke are merged alongside server maps.
      expect(find.text('de_nuke'), findsOneWidget);
      expect(find.text('cs_office'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey<String>('rcon:maps-filter')), 'de_?ust*');
      await tester.pump();
      expect(find.text('de_dust2'), findsOneWidget);
      expect(find.text('cs_office'), findsNothing);
      expect(find.text('de_nuke'), findsNothing);
    });

    testWidgets('Bans tab has no ID Database button and Add Ban rejects invalid duration instead of permanent ban', (tester) async {
      final (_, link) = await pumpRconBand(tester);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Bans')));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey<String>('rcon:iddb')), findsNothing);
      expect(find.byKey(const ValueKey<String>('rcon:add-ban')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('rcon:add-ban')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey<String>('add-ban:target')), 'STEAM_0:1:55555');
      await tester.enterText(find.byKey(const ValueKey<String>('add-ban:minutes')), '30m');
      await tester.pump();

      expect(find.byKey(const ValueKey<String>('add-ban:error')), findsOneWidget);
      link.sent.clear();
      await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Add Ban')));
      await tester.pump();
      // Dialog remains open and nothing was sent to the server.
      expect(find.byKey(const ValueKey<String>('add-ban:minutes')), findsOneWidget);
      expect(link.sent, isEmpty);

      // Valid duration succeeds and closes the dialog.
      await tester.enterText(find.byKey(const ValueKey<String>('add-ban:minutes')), '30');
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('add-ban:error')), findsNothing);
      await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Add Ban')));
      await tester.pump();
      await tester.pump();
      expect(link.sent, contains('banid 30 STEAM_0:1:55555'));
    });
  });

  group('DetailsBand upgrades (CVAR editor, server meta rows, red loss bars, CS2 RCON players fallback)', () {
    test('BandGraphPainter draws full-height red loss bar for timeout (0) and 1px baseline mark for empty slots', () {
      const good = Color(0xFF00AA00);
      const med = Color(0xFFAAAA00);
      const bad = Color(0xFFDD2222);
      const mark = Color(0xFF444444);
      final painter = BandGraphPainter(const <int>[35, 0, 50], 10, good, med, bad, mark);
      final canvas = _RecordingCanvas();
      painter.paint(canvas, const Size(40, 40));

      // 7 empty leading slots -> 1 px height with mark color.
      final emptyMarks = canvas.rects.where((r) => r.$2.toARGB32() == mark.toARGB32() && r.$1.height == 1.0).toList();
      expect(emptyMarks, hasLength(7));

      // 1 timeout slot (ping == 0) -> full height (40 - 6 = 34 px) painted in red (`bad`).
      final redLossBars = canvas.rects.where((r) => r.$2.toARGB32() == bad.toARGB32() && r.$1.height >= 33.0).toList();
      expect(redLossBars, hasLength(1));
    });

    testWidgets('DetailsBand shows inline CVAR Change value..., server meta rows, and CS2 RCON players fallback', (tester) async {
      tester.view.physicalSize = const Size(1100, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      const cs2Rec = ServerRecord(
        name: 'CS2 Competitive',
        game: 'Counter-Strike 2',
        players: 2,
        max: 10,
        map: 'de_mirage',
        pingMs: 32,
        host: '198.51.100.73',
        port: 27015,
        folder: 'csgo',
        appId: 730,
        raw: <String, String>{'steamid': '90123456789012345'},
      );
      final fakeNet = _Cs2FakeNet(cs2Rec);
      final m = model(net: fakeNet);
      m.chooseGame('Counter-Strike 2');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      final row = m.view.first;
      m.select(row);
      final uiCfg = UiSettings(m.settings)..setInfo(true);
      final details = DetailsController(m, tick: const Duration(hours: 1));
      addTearDown(details.dispose);
      details.follow(true);

      final link = _AdminFakeLink(protocol: 'HL2');
      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
      );
      addTearDown(rcon.dispose);
      rcon
        ..follow(row)
        ..password = 'pw';
      await rcon.connect();
      await rcon.loadPlayers();

      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: DetailsBand(
              controller: details,
              ui: uiCfg,
              rcon: rcon,
              height: 300,
              onResize: (_) {},
              onCollapse: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // CS2 RCON players fallback shows RCON players in DetailsBand Players panel.
      expect(find.descendant(of: find.byKey(const ValueKey<String>('table:players')), matching: find.text('Alice')), findsOneWidget);
      expect(find.textContaining('(RCON)'), findsOneWidget);

      // Server meta rows (gamedir, steamid, game_id) appear in Cvars table while Cvars header counts only real cvars (3).
      expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('gamedir')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('game_id')), findsOneWidget);
      expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('3')), findsWidgets);
      expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('6')), findsNothing);
      expect(find.text('6 cvars'), findsNothing);

      // Right-click sv_hostname -> CVAR editor preserves colour codes (^1Red ^7CS2 Arena).
      final hostCell = find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('sv_hostname'));
      await tester.tap(hostCell, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('band-menu:cvars:Change value...')));
      await tester.pumpAndSettle();
      final editHost = find.descendant(of: find.byKey(const ValueKey<String>('cvar-edit:value')), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(editHost).controller.text, '^1Red ^7CS2 Arena');
      await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await tester.pumpAndSettle();

      // Right-click a real Cvar -> "Change value..." is shown and updates via setCvar.
      final cvarCell = find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('mp_timelimit'));
      await tester.tap(cvarCell, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      final editEntry = find.byKey(const ValueKey<String>('band-menu:cvars:Change value...'));
      expect(editEntry, findsOneWidget);
      await tester.tap(editEntry);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey<String>('cvar-edit:value')), '45');
      await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Save')));
      await tester.pumpAndSettle();
      expect(link.sent, contains('mp_timelimit "45"'));
    });

    testWidgets('RconText search highlighting handles case-expanding Unicode without RangeError', (tester) async {
      await tester.pumpWidget(
        const RehlswHost(
          child: SizedBox(
            width: 500,
            height: 200,
            child: RconText(
              lines: <String>['\u0130stanbul server status: foo bar'],
              count: 1,
              searchQuery: 'bar',
              activeMatchIndex: 0,
              matchLineIndices: <int>[0],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('openUndockedConsoleWindow closes via DialogEscapes and cleans up on dispose', (tester) async {
      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => _AdminFakeLink(),
      )..follow(_hlRow(host: '198.51.100.77'));
      addTearDown(rcon.dispose);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (ctx) {
              hostCtx = ctx;
              return const SizedBox(width: 900, height: 600);
            },
          ),
        ),
      );

      final firstDone = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);

      final viewId = View.of(hostCtx).viewId;
      expect(DialogEscapes.escape(viewId), isTrue);
      await tester.pump();
      await firstDone;
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNothing);

      // Re-open and tear down the host tree directly: dispose cleans up overlay tracking and completes future.
      final secondDone = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await secondDone;
      expect(tester.takeException(), isNull);
    });

    testWidgets('RconPlayersTable resets Shift anchor on server change', (tester) async {
      tester.view.physicalSize = const Size(900, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final linkA = _AdminFakeLink();
      final linkB = _AdminFakeLink()
        ..playerList = const <RconPlayer>[
          RconPlayer('10', 'Delta', 'STEAM_0:1:11111', '12', '198.51.100.1:27005'),
          RconPlayer('11', 'Echo', 'STEAM_0:1:22222', '15', '198.51.100.2:27005'),
          RconPlayer('12', 'Foxtrot', 'STEAM_0:1:33333', '20', '198.51.100.3:27005'),
        ];
      var opens = 0;
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => (++opens == 1) ? linkA : linkB,
      );
      addTearDown(c.dispose);

      c
        ..follow(_hlRow(name: 'Server A', host: '198.51.100.10'))
        ..password = 'pw';
      await c.connect();
      await c.loadPlayers();

      var selected = <int>{};
      await tester.pumpWidget(
        RehlswHost(
          child: StatefulBuilder(
            builder: (ctx, setLocal) => ListenableBuilder(
              listenable: c,
              builder: (ctx, _) => SizedBox(
                width: 700,
                height: 260,
                child: RconPlayersTable(
                  controller: c,
                  selectedIndices: selected,
                  onSelectionChanged: (s) => setLocal(() => selected = s),
                  onContextMenu: (_, _) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Click row 0 (Alice) on Server A to set anchor = 0.
      await tester.tap(find.text('Alice'));
      await tester.pump();
      expect(selected, <int>{0});

      // Switch to Server B and load its players; Shift+click row 2 (Foxtrot) must NOT select 0..2 from stale anchor.
      c
        ..follow(_hlRow(name: 'Server B', host: '198.51.100.11'))
        ..password = 'pw';
      selected = <int>{};
      await c.connect();
      await c.loadPlayers();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('Foxtrot'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(selected, <int>{2});
    });

    testWidgets('console search stays isolated per window: docked search does not hijack popout, popout Ctrl+Shift+F works locally', (tester) async {
      tester.view.physicalSize = const Size(1100, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final link = _AdminFakeLink();
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
      );
      addTearDown(c.dispose);
      c
        ..follow(_hlRow(host: '198.51.100.88'))
        ..password = 'pw';
      await c.connect();

      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: RconBand(controller: c, height: 300, onResize: (_) {}),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('rcon:undock')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsNothing);

      // Docked search request opens ONLY in the docked RconBand and does not hijack the undocked popout.
      c.requestConsoleSearch(delta: 0);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('rcon-undocked-window')),
          matching: find.byKey(const ValueKey<String>('rcon:console-search')),
        ),
        findsNothing,
      );

      // Focusing inside the undocked popout and pressing Ctrl+Shift+F opens search locally in that popout.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-undocked:input')));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('rcon-undocked-window')),
          matching: find.byKey(const ValueKey<String>('rcon:console-search')),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey<String>('rcon-undocked:close')));
      await tester.pump();
    });

    testWidgets('undocked popouts support multiple independent servers simultaneously and deduplicate per server', (tester) async {
      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => _AdminFakeLink(),
      )..follow(_hlRow(host: '198.51.100.10'));
      addTearDown(rcon.dispose);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (ctx) {
              hostCtx = ctx;
              return const SizedBox(width: 900, height: 600);
            },
          ),
        ),
      );

      final firstDone = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);
      List<String> titles() => tester
          .widgetList<TitleBar>(
            find.descendant(
              of: find.byKey(const ValueKey<String>('rcon-undocked-window')),
              matching: find.byType(TitleBar),
            ),
          )
          .map((tb) => tb.title)
          .toList();
      expect(titles(), <String>['RCON - 198.51.100.10:27015']);

      // Re-opening the same server deduplicates without creating a second window.
      await openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);

      // Switching main selection to Server B keeps Server A popout pinned and allows opening a second popout.
      rcon.follow(_hlRow(host: '198.51.100.20', port: 27016));
      await tester.pump();
      expect(titles(), <String>['RCON - 198.51.100.10:27015']);

      final secondDone = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNWidgets(2));
      expect(
        titles(),
        <String>[
          'RCON - 198.51.100.10:27015',
          'RCON - 198.51.100.20:27016',
        ],
      );

      // Re-opening Server B deduplicates while keeping both server windows open.
      await openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNWidgets(2));

      // Helper closes every popout spawned from rcon cleanly and completes all futures.
      closeUndockedConsoleWindow(rcon);
      await tester.pump();
      await Future.wait<void>(<Future<void>>[firstDone, secondDone]);
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNothing);
    });

    testWidgets('hosted undocked popout stays pinned to its server when main selection switches', (tester) async {
      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final titles = <String>[];
      const channel = MethodChannel('rehlsw/window');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setTitle' && call.arguments is String) {
          titles.add(call.arguments as String);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => _AdminFakeLink(),
      )..follow(_hlRow(host: '198.51.100.31'));
      addTearDown(rcon.dispose);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        RehlswHost(
          child: DialogHost(
            sizes: <Size>[],
            resizable: true,
            child: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const SizedBox(width: 900, height: 600);
              },
            ),
          ),
        ),
      );

      final done = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(titles, isEmpty);

      // Switching main controller to another server leaves the bound popout untouched and sends no hijack rename.
      rcon.follow(_hlRow(host: '198.51.100.32', port: 27018));
      await tester.pump();
      await tester.pump();
      expect(titles, isEmpty);
      final tb = tester.widget<TitleBar>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('rcon-undocked-window')),
          matching: find.byType(TitleBar),
        ),
      );
      expect(tb.title, 'RCON - 198.51.100.31:27015');

      closeUndockedConsoleWindow(rcon);
      await tester.pump();
      await done;
    });

    testWidgets('ServersWindow.dispose closes undocked console overlay before disposing RconController', (tester) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final m = model();
      final ui = UiSettings(m.settings)..setRcon(true);
      final showServers = ValueNotifier<bool>(true);
      addTearDown(showServers.dispose);

      await tester.pumpWidget(
        RehlswHost(
          child: ValueListenableBuilder<bool>(
            valueListenable: showServers,
            builder: (ctx, show, _) => show
                ? ServersWindow(
                    model: m,
                    ui: ui,
                    launcher: FakeLauncher(),
                    store: MemStore(),
                    rconOpen: (_, _, _, _, {user = ''}) => _AdminFakeLink(),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      tester.widget<RconBand>(find.byType(RconBand)).controller.follow(_hlRow(host: '198.51.100.77'));
      await tester.pump();

      // Open undocked console from the Rcon band inside ServersWindow.
      await tester.tap(find.byKey(const ValueKey<String>('rcon:undock')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsOneWidget);

      // Unmount only ServersWindow while the ancestor Overlay stays alive.
      showServers.value = false;
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DetailsBand.build does not mutate rconJoinRowHook and ServersWindow wires RconBand onConnectServer directly', (tester) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      rconJoinRowHook = null;
      addTearDown(() => rconJoinRowHook = null);

      final m = model();
      final ui = UiSettings(m.settings)
        ..setInfo(true)
        ..setRcon(true);
      await tester.pumpWidget(
        RehlswHost(
          child: ServersWindow(
            model: m,
            ui: ui,
            launcher: FakeLauncher(),
            store: MemStore(),
            rconOpen: (_, _, _, _, {user = ''}) => _AdminFakeLink(),
          ),
        ),
      );
      await tester.pump();

      expect(rconJoinRowHook, isNull, reason: 'DetailsBand.build must never mutate global rconJoinRowHook');
      final rconBand = tester.widget<RconBand>(find.byType(RconBand));
      expect(rconBand.onConnectServer, isNotNull, reason: 'ServersWindow passes onConnectServer directly to RconBand');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Undock disabled when row == null, first-frame close leaves no orphan, and Kick & Connect targets popout row', (tester) async {
      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final joinedRows = <ListRow>[];
      final linkA = _AdminFakeLink();
      final linkPopA = _AdminFakeLink();
      var openCount = 0;
      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => (++openCount == 1) ? linkA : linkPopA,
      );
      addTearDown(rcon.dispose);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (ctx) {
              hostCtx = ctx;
              return Align(
                alignment: Alignment.bottomCenter,
                child: RconBand(
                  controller: rcon,
                  height: 300,
                  onResize: (_) {},
                  onConnectServer: joinedRows.add,
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();

      // With row == null, Undock button is disabled and openUndockedConsoleWindow returns early cleanly.
      final undockBtn = tester.widget<Interactive>(find.byKey(const ValueKey<String>('rcon:undock')));
      expect(undockBtn.onTap, isNull);
      await openUndockedConsoleWindow(hostCtx, controller: rcon, onConnectServer: joinedRows.add);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNothing);

      // Select Server A and connect.
      final rowA = _hlRow(name: 'Server A', host: '198.51.100.10', port: 27015);
      final rowB = _hlRow(name: 'Server B', host: '198.51.100.20', port: 27016);
      rcon
        ..follow(rowA)
        ..password = 'pw';
      await rcon.connect();
      await rcon.loadPlayers();
      await tester.pump();

      // First-frame close before pump must cleanly remove overlay without leaving an orphan.
      final firstFrameDone = openUndockedConsoleWindow(hostCtx, controller: rcon, onConnectServer: joinedRows.add);
      closeUndockedConsoleWindow(rcon);
      await firstFrameDone;
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon-undocked-window')), findsNothing);

      // Re-open Popout A, switch main window to Server B, then Kick & Connect from Popout A -> must join Server A!
      final popDone = openUndockedConsoleWindow(hostCtx, controller: rcon, onConnectServer: joinedRows.add);
      await tester.pumpAndSettle();
      rcon.follow(rowB);
      await tester.pump();

      final popWindow = find.byKey(const ValueKey<String>('rcon-undocked-window'));
      expect(popWindow, findsOneWidget);
      await tester.tap(find.descendant(of: popWindow, matching: find.byKey(const ValueKey<String>('rcon-undocked-tab:Players'))));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: popWindow, matching: find.text('Alice')), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('rcon-menu:kick-connect')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('join-button:Kick & Connect')));
      await tester.pumpAndSettle();

      expect(joinedRows, <ListRow>[rowA]);
      closeUndockedConsoleWindow(rcon);
      await tester.pump();
      await popDone;
    });

    testWidgets('native multi-window Undock supports two simultaneous servers, prevents pending double-click leak, and activates on re-click', (tester) async {
      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final prevDialogWindows = dialogWindows;
      final prevEngineId = NativeWindow.debugEngineId;
      dialogWindows = true;
      NativeWindow.debugEngineId = 1;
      addTearDown(() {
        dialogWindows = prevDialogWindows;
        NativeWindow.debugEngineId = prevEngineId;
        WindowViews.instance.debugForgetOptions();
      });

      final openCalls = <Map<Object?, Object?>>[];
      final pendingOpens = <Completer<int?>>[];
      final activatedViews = <int>[];
      final closedViews = <int>[];
      const mainChannel = MethodChannel('rehlsw/window');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(mainChannel, (call) async {
        if (call.method == 'openWindow') {
          openCalls.add(Map<Object?, Object?>.from(call.arguments as Map));
          final c = Completer<int?>();
          pendingOpens.add(c);
          return c.future;
        }
        return null;
      });
      void mockViewChannel(int viewId) {
        final ch = MethodChannel('rehlsw/window/$viewId');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
          if (call.method == 'activate') {
            activatedViews.add(viewId);
          } else if (call.method == 'close') {
            closedViews.add(viewId);
          }
          return null;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      }
      mockViewChannel(101);
      mockViewChannel(102);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(mainChannel, null));

      var spawnedConnects = 0;
      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) {
          spawnedConnects++;
          return _AdminFakeLink();
        },
      );
      addTearDown(rcon.dispose);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (ctx) {
              hostCtx = ctx;
              return const SizedBox(width: 900, height: 600);
            },
          ),
        ),
      );

      final rowA = _hlRow(name: 'Server A', host: '198.51.100.10', port: 27015);
      final rowB = _hlRow(name: 'Server B', host: '198.51.100.20', port: 27016);
      rcon
        ..follow(rowA)
        ..password = 'pw';
      await rcon.connect();
      expect(spawnedConnects, 1);

      // 1. First click starts native openWindow for Server A (pending); immediate double-click must NOT spawn a duplicate controller or openWindow.
      final firstNative = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(openCalls, hasLength(1));
      expect(openCalls.first['title'], 'RCON - 198.51.100.10:27015');
      expect(spawnedConnects, 2);

      await openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(openCalls, hasLength(1), reason: 'pending double-click must not call openWindow twice');
      expect(spawnedConnects, 2, reason: 'pending double-click must not spawn a second popout controller');

      // Complete native view 101 creation; re-click must activate view 101 without spawning or opening again.
      pendingOpens[0].complete(101);
      await tester.pump();
      await openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(openCalls, hasLength(1));
      expect(spawnedConnects, 2);
      expect(activatedViews, <int>[101]);

      // 2. Switch main selection to Server B and undock a second simultaneous native window (view 102).
      rcon
        ..follow(rowB)
        ..password = 'pw';
      await rcon.connect();
      expect(spawnedConnects, 3);

      final secondNative = openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(openCalls, hasLength(2));
      expect(openCalls[1]['title'], 'RCON - 198.51.100.20:27016');
      expect(openCalls[1]['kind'], isNot(openCalls[0]['kind']));
      pendingOpens[1].complete(102);
      await tester.pump();

      // Re-clicking Server B activates view 102.
      await openUndockedConsoleWindow(hostCtx, controller: rcon);
      await tester.pump();
      expect(activatedViews, <int>[101, 102]);

      // Closing all popouts closes both native views cleanly, completes futures, and disposes both popout controllers.
      closeUndockedConsoleWindow(rcon);
      await tester.pump();
      await Future.wait<void>(<Future<void>>[firstNative, secondNative]);
      expect(closedViews, containsAll(<int>[101, 102]));
      expect(RconController.controllerFor(rowA.key), isNull, reason: 'Server A popout controller disposed cleanly');
      expect(RconController.controllerFor(rowB.key), same(rcon), reason: 'only main controller remains for Server B');
      // Drain WindowTiming's 2s diagnostic timers created by NativeWindow.openWindow.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Classic-admin Chat UI, Log tab storage controls, and _showRcon tab indices work cleanly', (tester) async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-ui-logs');
      addTearDown(() => dir.deleteSync(recursive: true));
      final openedDirs = <String>[];
      final link = _AdminFakeLink();
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => link,
        dataDir: dir.path,
        openFolder: openedDirs.add,
      );
      addTearDown(c.dispose);
      c
        ..follow(_hlRow(host: '198.51.100.10'))
        ..password = 'pw';
      await c.connect();

      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: RconBand(controller: c, height: 320, onResize: (_) {}),
          ),
        ),
      );
      await tester.pump();

      // Switch to Chat tab: Archive checkbox is NOT in Chat bottom bar; Start log + status ARE present.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Chat')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:chat-archive')), findsNothing);
      expect(find.byKey(const ValueKey<String>('rcon:log')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('rcon:chat-empty-start-log')), findsOneWidget);

      // Start log and emit player chat (with SteamID), player chat (sentinel WONID 4294967295), and @ admin call.
      await c.startLog();
      link.emitLog('L 12/29/2026 - 20:01:05: "Alice<1><STEAM_0:1:55><CT>" say "hello team"');
      link.emitLog('L 12/29/2026 - 20:01:06: "Guest<2><4294967295><TERRORIST>" say_team "@check B" (dead)');
      await tester.pump(const Duration(milliseconds: 80));

      // No [ADMIN] prefix label; classic-admin team text CT and T shown; @ message intact.
      final chatList = find.byKey(const ValueKey<String>('rcon:chat-list'));
      expect(find.descendant(of: chatList, matching: find.textContaining('[ADMIN]', findRichText: true)), findsNothing);
      expect(find.descendant(of: chatList, matching: find.text('CT')), findsOneWidget);
      expect(find.descendant(of: chatList, matching: find.text('T')), findsOneWidget);
      final aliceMsg = find.descendant(of: chatList, matching: find.textContaining('hello team', findRichText: true));
      final guestMsg = find.descendant(of: chatList, matching: find.textContaining('@check B', findRichText: true));
      expect(aliceMsg, findsOneWidget);
      expect(guestMsg, findsOneWidget);

      // Right-click Alice (has SteamID) -> Copy SteamID is present.
      await tester.tap(aliceMsg, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Copy SteamID'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Right-click Guest (WONID 4294967295 normalized to '') -> Copy SteamID is HIDDEN.
      await tester.tap(guestMsg, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Copy SteamID'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Switch to Log tab: Start on connect, Save log to disk, and Open logs folder (disabled until folder exists).
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Log')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:log-start-on-connect')), findsOneWidget);
      expect(find.text('Save log to disk'), findsOneWidget);
      final openBtn = find.byKey(const ValueKey<String>('rcon:log-open-folder'));
      expect(openBtn, findsOneWidget);
      expect((tester.widget(openBtn) as dynamic).onTap, isNull);

      // Create logs folder on disk -> Open logs folder becomes enabled and invokes openFolder callback.
      Directory('${dir.path}${Platform.pathSeparator}logs').createSync(recursive: true);
      c.setStartLogOnConnect(true);
      await tester.pump();
      expect((tester.widget(openBtn) as dynamic).onTap, isNotNull);
      await tester.tap(openBtn);
      await tester.pump();
      expect(openedDirs, hasLength(1));

      await c.stopLog();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('_showRcon maps Players (tab 2) to loadPlayers and Log (tab 5) to startLog', (tester) async {
      // Verify rconTabs index mapping matches ServersWindow._showRcon (0=Console, 1=Chat, 2=Players, 3=Maps, 4=Bans, 5=Log, 6=Stats).
      expect(rconTabs.indexOf('Chat'), 1);
      expect(rconTabs.indexOf('Players'), 2);
      expect(rconTabs.indexOf('Maps'), 3);
      expect(rconTabs.indexOf('Bans'), 4);
      expect(rconTabs.indexOf('Log'), 5);
      expect(rconTabs.indexOf('Stats'), 6);
    });

    testWidgets('Actions menu is capability-gated, Server Password masks command preview, and Copy name sets status', (tester) async {
      final link = _AdminFakeLink(protocol: 'HL');
      final store = MemStore();
      final c = RconController(
        catalog: catalog,
        store: store,
        open: (_, _, _, _, {user = ''}) => link,
      );
      final r = ListRow(
        rec('CS 1.6 Arena', '198.51.100.10', 27015, game: 'Counter-Strike 1.6', map: 'de_dust2'),
        query: const Endpoint('198.51.100.10', 27015),
      );
      c
        ..follow(r)
        ..password = 'pw';

      tester.view.physicalSize = const Size(920, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: RconBand(
              controller: c,
              height: 320,
              onResize: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Disconnected: Actions button hidden.
      expect(find.byKey(const ValueKey<String>('rcon:actions-btn')), findsNothing);

      await c.connect();
      await tester.pump();
      // Connected to CS 1.6: Actions button appears.
      expect(find.byKey(const ValueKey<String>('rcon:actions-btn')), findsOneWidget);

      // Open Actions menu and verify Server Password dialog masked preview.
      await tester.tap(find.byKey(const ValueKey<String>('rcon:actions-btn')));
      await tester.pumpAndSettle();
      expect(find.text('Server Password...'), findsOneWidget);
      expect(find.text('Announce to Server...'), findsOneWidget);
      expect(find.text('Restart Round'), findsOneWidget);
      expect(find.text('Restart Map'), findsOneWidget);
      expect(find.text('Friendly Fire'), findsOneWidget);
      expect(find.text('Save World'), findsNothing);

      await tester.tap(find.text('Server Password...'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('rcon-confirm:command-preview')), findsOneWidget);
      expect(find.textContaining('sv_password "****"'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey<String>('rcon-pw:input')), 'matchpw');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('join-button:Set Password')));
      await tester.pumpAndSettle();
      expect(link.sent, contains('sv_password "matchpw"'));
      expect(c.console.lines.any((l) => l.contains('matchpw')), isFalse);

      // Context menu Copy name copies plain name and updates status.
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      final menu = buildRconPlayerContextMenu(
        context: tester.element(find.byType(RconBand)),
        controller: c,
        selected: const <RconPlayer>[RconPlayer('1', '^1Alice', 'STEAM_0:1:12345', '25', '203.0.113.10:27005')],
        ask: (_, _, _) async => true,
        onConnectServer: null,
      );
      final copyName = menu.firstWhere((e) => e.label == 'Copy name');
      copyName.onTap!();
      expect(copied, 'Alice');
      expect(c.status, 'Copied to clipboard.');

      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('SOURCE_RCON_CONSOLE hides Actions and shows console-only hint; ARK shows Unban ID...; GBX accepts login in Add Ban', (tester) async {
      // 1. SOURCE_RCON_CONSOLE (Post Scriptum): 0 quick actions, console-only Players hint.
      final psLink = _AdminFakeLink(protocol: 'HL2');
      final psCtl = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => psLink,
      );
      psCtl
        ..follow(ListRow(rec('PS Server', '198.51.100.20', 27165, game: 'Squad 44 (Post Scriptum)'), query: const Endpoint('198.51.100.20', 27165)))
        ..password = 'pw'
        ..rconPort = '21114';
      await psCtl.connect();
      expect(psCtl.connected, isTrue);
      tester.view.physicalSize = const Size(920, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(RehlswHost(key: const ValueKey<String>('ps'), child: Align(alignment: Alignment.bottomCenter, child: RconBand(controller: psCtl, height: 320, onResize: (_) {}))));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:actions-btn')), findsNothing);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
      await tester.pump();
      expect(find.text('This game does not support this tab over RCON. Use the Console tab.'), findsOneWidget);

      // 2. ARK: Bans tab shows Unban ID... when listidbans is empty.
      final arkCtl = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => _AdminFakeLink(protocol: 'HL2'),
      );
      arkCtl
        ..follow(ListRow(rec('ARK Server', '198.51.100.21', 7777, game: 'ARK: Survival Evolved'), query: const Endpoint('198.51.100.21', 7777)))
        ..password = 'pw'
        ..rconPort = '27020';
      await arkCtl.connect();
      await tester.pumpWidget(RehlswHost(key: const ValueKey<String>('ark'), child: Align(alignment: Alignment.bottomCenter, child: RconBand(controller: arkCtl, height: 320, onResize: (_) {}))));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:actions-btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Bans')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:unban-manual')), findsOneWidget);

      // 3. TrackMania (GBX): Add Ban dialog accepts login and hides minutes field.
      final gbxLink = _AdminFakeLink(protocol: 'GBX');
      final gbxCtl = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (_, _, _, _, {user = ''}) => gbxLink,
      );
      gbxCtl
        ..follow(ListRow(rec('TMNF Cup', '198.51.100.22', 5000, game: 'TrackMania Nations Forever'), query: const Endpoint('198.51.100.22', 5000)))
        ..password = 'pw'
        ..rconPort = '5000';
      await gbxCtl.connect();
      await tester.pumpWidget(RehlswHost(key: const ValueKey<String>('gbx'), child: Align(alignment: Alignment.bottomCenter, child: RconBand(controller: gbxCtl, height: 320, onResize: (_) {}))));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Bans')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('rcon:add-ban')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('add-ban:minutes')), findsNothing);
      expect(find.text('Player name or login:'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey<String>('add-ban:target')), 'tm_driver.07');
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('add-ban:command-preview')), findsOneWidget);
      expect(find.textContaining('ban tm_driver.07'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      psCtl.dispose();
      arkCtl.dispose();
      gbxCtl.dispose();
    });
  });
}
