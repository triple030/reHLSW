import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/rcon_band_header.dart';
import 'package:rehlsw/ui/servers/rcon_chat_tab.dart';
import 'package:rehlsw/ui/servers/rcon_players_tab.dart';
import 'package:rehlsw/ui/servers/rcon_workspace.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/field.dart';
import 'package:rehlsw_core/io.dart' show FirewallDiagnosis, FirewallStatus;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// A server behind the rcon link: password "secret", answers from tables, every command kept.
class FakeRcon implements RconLink {
  FakeRcon(this.password, this.protocol);
  final String password;
  @override
  final String protocol;
  final List<String> sent = <String>[];
  @override
  void Function(String dir, String text)? traffic;
  bool logOn = false;
  void Function(String line)? _line;

  /// The answer to status (the players table).
  String statusText = status;

  /// The bans of the server.
  List<RconBan> banList = const <RconBan>[RconBan('IP', '192.0.2.99', '')];

  static const String status = 'map: q3dm6\nnum score ping name            lastmsg address               qport rate\n'
      '  0    31   28 Ben                   0 203.0.113.41:27960     1234 25000\n'
      '  2    22   52 Hex                  50 203.0.113.63:27960     2048 25000\n';

  Future<String> _cmd(String c) async {
    if (password != 'secret') {
      throw const RconError('Wrong Rcon password.');
    }
    sent.add(c);
    traffic?.call('> ', c);
    final a = switch (c) {
      'status' => statusText,
      'version' => '"version" is:"ioq3 1.36"\n',
      'dir maps/game/mp .map' || 'fdir *.bsp' => 'q3dm6.bsp\nq3dm17.bsp\nq3tourney4.bsp\n',
      _ => '',
    };
    if (a.isNotEmpty) {
      traffic?.call('< ', a);
    }
    return a;
  }

  @override
  bool get hasKickChange => false;
  @override
  bool get canLog => protocol == 'HL' || protocol == 'HL2';
  @override
  Future<String> connect() => _cmd('status');
  @override
  Future<String> exec(String command) => _cmd(command);
  @override
  Future<String> version() async => parseRconVersion(await _cmd('version'));
  @override
  Future<List<RconPlayer>> players() async => parseRconPlayers(await _cmd('status'));
  @override
  Future<List<(String, String)>> mapFiles() async => parseRconMapFiles(await _cmd('fdir *.bsp'));
  @override
  Future<List<RconBan>> bans() async {
    await _cmd('g_banIPs');
    return banList;
  }

  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) => _cmd(reason.isEmpty ? 'clientkick ${p.slot}' : 'clientkick ${p.slot} "$reason"');
  @override
  Future<String> say(String text) => _cmd('say "$text"');
  @override
  Future<String> ban(RconPlayer p, int minutes) => _cmd('addip ${p.address.split(':').first}');
  @override
  Future<String> unban(RconBan b) => _cmd('removeip ${b.value}');
  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) => _cmd('map $map');
  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    logOn = true;
    _line = onLine;
    return '127.0.0.1:40000';
  }

  void logLine(String l) => _line?.call(l);
  @override
  Future<void> stopLog() async => logOn = false;
  @override
  void close() {}
}

void main() {
  late List<FakeRcon> links;

  RconLink open(String host, int port, String pw, RconSet set, {String user = ''}) {
    final l = FakeRcon(pw, set.protocol);
    links.add(l);
    return l;
  }

  setUp(() => links = <FakeRcon>[]);

  Future<(UiSettings, MemStore)> start(WidgetTester tester, {bool select = true, MemStore? store}) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    if (select) {
      m.select(m.view.firstWhere((r) => r.rec.name == 'Server 1'));
    }
    final ui = UiSettings(m.settings)..setInfo(false);
    final s = store ?? MemStore();
    await pumpApp(tester, m, ui: ui, store: s, rconOpen: open);
    return (ui, s);
  }

  Future<void> connect(WidgetTester tester, {String pw = 'secret'}) async {
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), pw);
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
  }

  Finder inBand(Finder f) => find.descendant(of: find.byType(RconBand), matching: f);

  testWidgets('Rcon toggles its own band (211, above the filters, the Preview tab stays); the button shows on (06 S0)', (tester) async {
    final (ui, _) = await start(tester);
    expect(find.byType(RconBand), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    expect(ui.rcon, isTrue);
    expect(ui.info, isFalse);
    expect(tester.getSize(find.byType(RconBand)).height, 211);
    expect(find.byKey(const ValueKey<String>('info-tab')), findsOneWidget);
    expect(find.byType(DetailsBand), findsNothing);
    expect(inBand(find.text('Rcon')), findsWidgets);
    expect(inBand(find.text('Server 1')), findsOneWidget);
    expect(inBand(find.text('198.51.100.2:27960')), findsOneWidget);
    for (final t in ['Console', 'Players', 'Maps', 'Bans', 'Log', 'Stats']) {
      expect(inBand(find.text(t)), findsWidgets, reason: t);
    }
    // Info opens its band above; Rcon stays; Rcon again closes it
    await tester.tap(find.byKey(const ValueKey<String>('button:info')));
    await tester.pump();
    expect(ui.rcon, isTrue);
    expect(tester.getBottomLeft(find.byType(DetailsBand)).dy, tester.getTopLeft(find.byType(RconBand)).dy);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    expect(find.byType(RconBand), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('band splitter: header and tabs anchored at the top, the console grows, the bottom stays; minimum and the list rows kept', (tester) async {
    final (ui, _) = await start(tester);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    final band = find.byType(RconBand);
    final bottom = tester.getBottomLeft(band).dy;
    final console = find.byKey(const ValueKey<String>('rcon:console'));
    final h0 = tester.getSize(console).height;
    expect(h0, 112);
    expect(tester.getTopLeft(console).dy - tester.getTopLeft(band).dy, 60);
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, -50));
    await tester.pump();
    expect(tester.getSize(band).height, 261);
    expect(tester.getBottomLeft(band).dy, bottom);
    expect(tester.getSize(console).height, h0 + 50);
    expect(tester.getTopLeft(console).dy - tester.getTopLeft(band).dy, 60);
    expect(ui.rconHeight, 261);
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, 500));
    await tester.pump();
    expect(tester.getSize(band).height, 147);
    expect(tester.getSize(console).height, greaterThanOrEqualTo(48));
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, -900));
    await tester.pump();
    expect(tester.getSize(find.byType(ServerList)).height, greaterThanOrEqualTo(18 + 5 * 17));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('password masked; Connect with Remember stores rconpw.HOST_PORT; Connected and Disconnect; a bad password says so', (tester) async {
    final (_, store) = await start(tester);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    final field = find.descendant(of: find.byKey(const ValueKey<String>('rcon:password')), matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(field).obscureText, isTrue);
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'nope');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Label>(find.byKey(const ValueKey<String>('rcon:status'))).text, 'Wrong Rcon password.');
    expect(inBand(find.text('Connect')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('rcon:remember')));
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('Connected')), findsOneWidget);
    expect(inBand(find.text('Disconnect')), findsOneWidget);
    expect(store.data['rconpw.198.51.100.2_27960'], 'secret');
    // the console shows the commands and answers, never the password
    final text = tester.widget<RconText>(find.byKey(const ValueKey<String>('rcon:console-text'))).lines.join('\n');
    expect(text, contains('> status'));
    expect(text, contains('Version: ioq3 1.36'));
    expect(text, isNot(contains('secret')));
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    expect(inBand(find.text('Connect')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('console input: Enter and Send run the command, up and down walk the history, the field is cleared', (tester) async {
    await start(tester);
    await connect(tester);
    final input = find.byKey(const ValueKey<String>('rcon:input'));
    await tester.enterText(input, 'g_gravity 800');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(links.last.sent.last, 'g_gravity 800');
    await tester.enterText(input, 'say hi');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:send')));
    await tester.pump();
    await tester.pump();
    expect(links.last.sent.last, 'say hi');
    final edit = find.descendant(of: input, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(edit).controller.text, '');
    await tester.tap(input);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(tester.widget<EditableText>(edit).controller.text, 'say hi');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(tester.widget<EditableText>(edit).controller.text, 'g_gravity 800');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tester.widget<EditableText>(edit).controller.text, 'say hi');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('12 R18b: the command line takes no click, focus or typing until connected; Disconnect disables it again', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    final input = find.byKey(const ValueKey<String>('rcon:input'));
    final edit = find.descendant(of: input, matching: find.byType(EditableText));
    bool focused() => tester.widget<EditableText>(edit).focusNode.hasFocus;
    expect(tester.widget<EditableText>(edit).readOnly, isTrue);
    await tester.tap(input);
    await tester.pump();
    expect(focused(), isFalse, reason: 'a click before the connect');
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<EditableText>(edit).readOnly, isFalse);
    await tester.tap(input);
    await tester.pump();
    expect(focused(), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    expect(inBand(find.text('Connect')), findsOneWidget);
    expect(tester.widget<EditableText>(edit).readOnly, isTrue);
    expect(focused(), isFalse, reason: 'the focus goes with the connection');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('console right click: Copy all copies the lines, Clear empties the console (R31a, old ServersRconPanel)', (tester) async {
    await start(tester);
    await connect(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    final console = find.byKey(const ValueKey<String>('rcon:console-text'));
    await tester.tap(console, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy all'));
    await tester.pumpAndSettle();
    expect(copied, contains('> status'));
    await tester.tap(console, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear').last);
    await tester.pumpAndSettle();
    expect(tester.widget<RconText>(console).lines, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Players: Kick and Ban ask first; Cancel sends nothing (R19)', (tester) async {
    await start(tester);
    await connect(tester);
    await tester.tap(inBand(find.text('Players')));
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('Hex')), findsOneWidget);
    await tester.tap(inBand(find.text('Hex')));
    await tester.pump();
    links.last.sent.clear();
    await tester.tap(find.byKey(const ValueKey<String>('rcon:kick')));
    await tester.pump();
    expect(find.text('Kick Hex from Server 1?'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('rcon-confirm:command-preview')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(links.last.sent, isEmpty);
    await tester.tap(find.byKey(const ValueKey<String>('rcon:kick')));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey<String>('join-dialog:Kick player')), matching: find.text('Kick')).first);
    await tester.pump();
    await tester.pump();
    expect(links.last.sent.first, 'clientkick 2');
    links.last.sent.clear();
    // Q3 only supports permanent bans: minutes field is hidden and confirmation says permanently.
    expect(find.byKey(const ValueKey<String>('rcon:minutes')), findsNothing);
    await tester.tap(inBand(find.text('Hex')));
    await tester.tap(find.byKey(const ValueKey<String>('rcon:ban')));
    await tester.pump();
    expect(find.text('Ban Hex permanently?'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('rcon-confirm:command-preview')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey<String>('join-dialog:Ban player')), matching: find.text('Ban')).first);
    await tester.pump();
    await tester.pump();
    expect(links.last.sent.first, 'addip 203.0.113.63');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Maps: Change Level asks first, double click too; Bans: Unban asks first (R22, R23)', (tester) async {
    await start(tester);
    await connect(tester);
    await tester.tap(inBand(find.text('Maps')));
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('q3dm17')), findsOneWidget);
    await tester.tap(inBand(find.text('q3dm17')));
    await tester.pump(const Duration(milliseconds: 400));
    links.last.sent.clear();
    await tester.tap(find.byKey(const ValueKey<String>('rcon:change')));
    await tester.pump();
    expect(find.text('Change the level of Server 1 to q3dm17?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('join-button:Change level')));
    await tester.pump();
    await tester.pump();
    expect(links.last.sent, ['map q3dm17']);
    await tester.tap(inBand(find.text('q3dm6')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(inBand(find.text('q3dm6')));
    await tester.pump();
    // the change made the list ask the server again (R24): its new name
    expect(find.text('Change the level of Server 1 new to q3dm6?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(links.last.sent, ['map q3dm17']);
    await tester.tap(inBand(find.text('Bans')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('192.0.2.99')));
    await tester.pump();
    links.last.sent.clear();
    await tester.tap(find.byKey(const ValueKey<String>('rcon:unban')));
    await tester.pump();
    expect(find.text('Lift the ban of 192.0.2.99?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey<String>('join-dialog:Unban')), matching: find.text('Unban')).last);
    await tester.pump();
    await tester.pump();
    expect(links.last.sent.first, 'removeip 192.0.2.99');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another server selected: disconnects and fills its remembered password (R17)', (tester) async {
    final st = MemStore()..data['rconpw.198.51.100.3_27960'] = 'secret';
    await start(tester, store: st);
    await connect(tester);
    expect(inBand(find.text('Connected')), findsOneWidget);
    // by its key: the fixture's fake rows carry the name Server 2 as well
    await tester.tap(find.byKey(const ValueKey<String>('row:198.51.100.3:27960')));
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('Server 2')), findsOneWidget);
    expect(inBand(find.text('Connected')), findsNothing);
    final field = find.descendant(of: find.byKey(const ValueKey<String>('rcon:password')), matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(field).controller.text, 'secret');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no server selected: the band says so and Connect does nothing', (tester) async {
    await start(tester, select: false);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    expect(inBand(find.text('Choose a server in the list.')), findsOneWidget);
    // nothing to connect to: the button is off, and Enter in the password field does nothing either
    expect(tester.widget<SkinButton>(find.byKey(const ValueKey<String>('rcon:connect'))).onTap, isNull);
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(links, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Enter in the password field connects; while connected it does not end the session', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    final pw = find.byKey(const ValueKey<String>('rcon:password'));
    expect(tester.widget<SkinButton>(find.byKey(const ValueKey<String>('rcon:connect'))).onTap, isNotNull);
    await tester.enterText(pw, 'secret');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('Connected')), findsOneWidget);
    expect(links, hasLength(1));
    // Enter again in the same field: the button is Disconnect now, Enter is not
    await tester.enterText(pw, 'secret');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('Connected')), findsOneWidget);
    expect(inBand(find.text('Disconnect')), findsOneWidget);
    expect(links, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a filter that hides the chosen ban or map takes the choice: Unban and Change Level go off', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.name == 'Server 1'));
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false), store: MemStore(), rconOpen: (host, port, pw, set, {user = ''}) {
      final l = FakeRcon(pw, set.protocol)..banList = const <RconBan>[RconBan('IP', '192.0.2.99', ''), RconBan('IP', '198.51.100.7', '')];
      links.add(l);
      return l;
    });
    await connect(tester);
    VoidCallback? tapOf(String key) => tester.widget<SkinButton>(find.byKey(ValueKey<String>(key))).onTap;

    await tester.tap(inBand(find.text('Bans')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('192.0.2.99')));
    await tester.pump();
    expect(tapOf('rcon:unban'), isNotNull);
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:bans-filter')), '198');
    await tester.pump();
    expect(inBand(find.text('192.0.2.99')), findsNothing);
    expect(inBand(find.text('198.51.100.7')), findsOneWidget);
    expect(tapOf('rcon:unban'), isNull, reason: 'the chosen ban is out of sight');
    // the choice is gone, not parked: the row is back and Unban stays off
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:bans-filter')), '');
    await tester.pump();
    expect(inBand(find.text('192.0.2.99')), findsOneWidget);
    expect(tapOf('rcon:unban'), isNull);
    // a filter that keeps the chosen ban in sight keeps the choice
    await tester.tap(inBand(find.text('198.51.100.7')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:bans-filter')), '198');
    await tester.pump();
    expect(tapOf('rcon:unban'), isNotNull);
    links.last.sent.clear();
    await tester.tap(find.byKey(const ValueKey<String>('rcon:unban')));
    await tester.pump();
    expect(find.text('Lift the ban of 198.51.100.7?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();

    await tester.tap(inBand(find.text('Maps')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('q3dm17')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tapOf('rcon:change'), isNotNull);
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:maps-filter')), 'q3t*');
    await tester.pump();
    expect(inBand(find.text('q3dm17')), findsNothing);
    expect(inBand(find.text('q3tourney4')), findsOneWidget);
    expect(tapOf('rcon:change'), isNull, reason: 'the chosen map is out of sight');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Stats tab of a Quake 3 server: no live log (R26)', (tester) async {
    await start(tester);
    await connect(tester);
    await tester.tap(inBand(find.text('Stats')));
    await tester.pump();
    expect(inBand(find.text('Quake 3 servers send no log over the network: no live stats.')), findsOneWidget);
    await tester.tap(inBand(find.text('Log')));
    await tester.pump();
    expect(inBand(find.text('The live log works for GoldSrc and Source servers only.')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Battlefield 1942: User and Port fields before Password, port 4711, connect goes to the typed port; Quake 3 has no Port (12 R15a, R17)', (tester) async {
    const bf = 'Battlefield 1942';
    final opened = <String>[];
    final m = model(net: FakeNet(internet: {bf: [rec('BF Night', '198.51.100.50', 14567, game: bf)]}));
    m.chooseGame(bf);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false), store: MemStore(), rconOpen: (host, port, pw, set, {user = ''}) {
      opened.add('$host:$port $user');
      final l = FakeRcon(pw, set.protocol);
      links.add(l);
      return l;
    });
    // the test font is about twice as wide as the real one: User, Port, Password and the status need more room here
    tester.view.physicalSize = const Size(1400, 744);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    final user = find.byKey(const ValueKey<String>('rcon:user'));
    final port = find.byKey(const ValueKey<String>('rcon:port'));
    final pw = find.byKey(const ValueKey<String>('rcon:password'));
    expect(port, findsOneWidget);
    expect(inBand(find.text('Port:')), findsOneWidget);
    expect(tester.widget<SkinField>(port).controller.text, '4711');
    expect(tester.getTopLeft(user).dx, lessThan(tester.getTopLeft(port).dx));
    expect(tester.getTopLeft(port).dx, lessThan(tester.getTopLeft(pw).dx));
    expect(tester.getSize(port).height, tester.getSize(user).height);
    expect(tester.getTopLeft(port).dy, tester.getTopLeft(user).dy);
    await tester.enterText(user, 'admin');
    await tester.enterText(port, '4712');
    await tester.enterText(pw, 'secret');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    expect(opened, ['198.51.100.50:4712 admin']);
    expect(inBand(find.text('Connected')), findsOneWidget);
    // Verify the header lays out cleanly across Windows (1320), Linux (1400), and narrow breakpoint widths without overflow.
    for (final width in const <double>[1320, 1400, 1180, 1050, 960]) {
      tester.view.physicalSize = Size(width, 744);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'unexpected overflow at width $width');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('12 R25: a click on a title sorts the table, numbers by value, again turns it; the selection stays with the person', (tester) async {
    links = <FakeRcon>[];
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.name == 'Server 1'));
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false), store: MemStore(), rconOpen: (host, port, pw, set, {user = ''}) {
      final l = FakeRcon(pw, set.protocol)
        ..statusText = '${FakeRcon.status}  4    7  100 Zed                   0 203.0.113.70:27960     4096 25000\n';
      links.add(l);
      return l;
    });
    await connect(tester);
    await tester.tap(inBand(find.text('Players')));
    await tester.pump();
    await tester.pump();
    List<String> order() {
      final l = ['Ben', 'Hex', 'Zed'];
      l.sort((a, b) => tester.getTopLeft(inBand(find.text(a))).dy.compareTo(tester.getTopLeft(inBand(find.text(b))).dy));
      return l;
    }

    expect(order(), ['Ben', 'Hex', 'Zed'], reason: 'the server order first');
    // rows of 17 px (R25)
    expect(tester.getTopLeft(inBand(find.text('Hex'))).dy - tester.getTopLeft(inBand(find.text('Ben'))).dy, 17);
    await tester.tap(inBand(find.text('Ping')));
    await tester.pump();
    expect(order(), ['Ben', 'Hex', 'Zed'], reason: '28, 52, 100 by value (as text 100 would come first)');
    await tester.tap(inBand(find.text('Ping')));
    await tester.pump();
    expect(order(), ['Zed', 'Hex', 'Ben']);
    await tester.tap(inBand(find.text('Hex')));
    await tester.pump();
    await tester.tap(inBand(find.text('Name')));
    await tester.pump();
    expect(order(), ['Ben', 'Hex', 'Zed']);
    links.last.sent.clear();
    await tester.tap(find.byKey(const ValueKey<String>('rcon:kick')));
    await tester.pump();
    expect(find.text('Kick Hex from Server 1?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Quake 3 shows no Port field (12 R15a)', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('rcon:port')), findsNothing);
    expect(inBand(find.text('Port:')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tight layout keeps password field usable (>= 90 px) and wraps without overflow', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[1]);
    final ui = UiSettings(m.settings)..setInfo(false)..setFilters(false);
    await pumpApp(tester, m, ui: ui, store: MemStore(), rconOpen: open);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    tester.view.physicalSize = const Size(520, 700);
    await tester.pump();
    final pw = tester.getSize(find.byKey(const ValueKey<String>('rcon:password')));
    expect(pw.width, greaterThanOrEqualTo(90));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Stats tab has Start/Stop log button and Log tab has NAT IP address field on GoldSrc/Source', (tester) async {
    const hl = 'Half-Life (Steam)';
    final m = model(net: FakeNet(internet: {hl: [rec('Retro CS', '198.51.100.40', 27015, game: hl)]}));
    m.chooseGame(hl);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false), store: MemStore(), rconOpen: open);
    await connect(tester);

    // Log tab shows external IP address field for NAT live logs.
    await tester.tap(inBand(find.text('Log')));
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('rcon:log-addr')), findsOneWidget);

    // Stats tab also has the Start log / Stop log button without switching back to Log.
    await tester.tap(inBand(find.text('Stats')));
    await tester.pump();
    final logBtn = find.byKey(const ValueKey<String>('rcon:log'));
    expect(logBtn, findsOneWidget);
    expect(tester.widget<SkinButton>(logBtn).label, 'Start log');
    await tester.tap(logBtn);
    await tester.pump();
    await tester.pump();
    expect(links.last.logOn, isTrue);
    expect(tester.widget<SkinButton>(logBtn).label, 'Stop log');
    await tester.tap(logBtn);
    await tester.pump();
    await tester.pump();
    expect(links.last.logOn, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  group('the band alone', () {
    const three = '${FakeRcon.status}  4    7  100 Zed                   0 203.0.113.70:27960     4096 25000\n';

    /// A controller connected to one server of [game], its players loaded.
    Future<RconController> connected(WidgetTester tester, {String game = q3, String statusText = FakeRcon.status}) async {
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) {
          final l = FakeRcon(pw, set.protocol)..statusText = statusText;
          links.add(l);
          return l;
        },
      );
      addTearDown(c.dispose);
      c
        ..follow(ListRow(rec('Server 1', '198.51.100.2', 27960, game: game), query: const Endpoint('198.51.100.2', 27960)))
        ..password = 'secret';
      await c.connect();
      await c.loadPlayers();
      return c;
    }

    Future<void> pumpBand(WidgetTester tester, RconController c, {void Function(ListRow row)? onConnectServer}) async {
      tester.view.physicalSize = const Size(1000, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: RconBand(controller: c, height: 300, onResize: (_) {}, onConnectServer: onConnectServer),
          ),
        ),
      );
      await tester.pump();
    }

    final table = find.byKey(const ValueKey<String>('rcon:players-table'));
    Set<int> chosen(WidgetTester tester) => tester.widget<RconPlayersTable>(table).selectedIndices;

    testWidgets('Players under 526 px: the columns shrink together, nothing overflows, a sorted title neither', (tester) async {
      final c = await connected(tester, statusText: three);
      tester.view.physicalSize = const Size(1000, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final w in const <double>[900, 526, 520, 400, 300, 200, 120]) {
        await tester.pumpWidget(
          RehlswHost(
            // a host of its own per width: the host keeps the child it was first built with
            key: ValueKey<double>(w),
            child: SizedBox(
              width: w,
              height: 160,
              child: RconPlayersTable(
                key: const ValueKey<String>('rcon:players-table'),
                controller: c,
                selectedIndices: const <int>{},
                onSelectionChanged: (_) {},
                onContextMenu: (_, _) {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'width $w');
        expect(tester.getSize(table).width, w);
        await tester.tap(find.byKey(const ValueKey<String>('rcon:sort:Ping')));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'width $w, sorted by Ping');
        // the five titles stand side by side inside the table
        final box = tester.getRect(table);
        var x = box.left;
        for (final title in const <String>['Slot', 'Name', 'ID', 'Ping', 'Address']) {
          final r = tester.getRect(find.byKey(ValueKey<String>('rcon:sort:$title')));
          expect(r.left, closeTo(x, 0.01), reason: 'width $w, $title');
          x = r.right;
        }
        expect(x, lessThanOrEqualTo(box.right + 0.01), reason: 'width $w');
      }
    });

    testWidgets('Players: a frame drawn below the last row chooses nobody', (tester) async {
      final c = await connected(tester, statusText: three);
      await pumpBand(tester, c);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
      await tester.pump();
      await tester.pump();
      await tester.tap(inBand(find.text('Hex')));
      await tester.pump();
      expect(chosen(tester), <int>{1});
      final zed = tester.getRect(inBand(find.text('Zed')));
      // a frame across the last two rows takes both
      await tester.dragFrom(Offset(zed.left + 40, zed.center.dy - 17), const Offset(60, 20));
      await tester.pump();
      expect(chosen(tester), <int>{1, 2});
      // 40 px under the last row: empty room only
      await tester.dragFrom(Offset(zed.left + 40, zed.bottom + 40), const Offset(60, 30));
      await tester.pump();
      expect(chosen(tester), isEmpty);
      expect(tester.widget<SkinButton>(find.byKey(const ValueKey<String>('rcon:kick'))).onTap, isNull);
    });

    testWidgets('Players: Shift takes the rows from the player clicked before, also after a new sort', (tester) async {
      final c = await connected(tester, statusText: three);
      await pumpBand(tester, c);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
      await tester.pump();
      await tester.pump();
      // Ben is the first player and the first row
      await tester.tap(inBand(find.text('Ben')));
      await tester.pump();
      expect(chosen(tester), <int>{0});
      // highest ping first: Zed, Hex, Ben. Ben is the last row now
      await tester.tap(find.byKey(const ValueKey<String>('rcon:sort:Ping')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('rcon:sort:Ping')));
      await tester.pump();
      expect(tester.getTopLeft(inBand(find.text('Zed'))).dy, lessThan(tester.getTopLeft(inBand(find.text('Ben'))).dy));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(inBand(find.text('Hex')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(chosen(tester), <int>{0, 1}, reason: 'Ben to Hex, not the first row (Zed) to Hex');
    });

    testWidgets('Chat: a list moved up without a drag (scroll bar, keys) stays there when a message comes', (tester) async {
      const hl = 'Half-Life (Steam)';
      String say(int i) => 'L 12/23/2026 - 14:15:00: "Alice<1><STEAM_0:1:12345><CT>" say "line $i"';
      final c = await connected(tester, game: hl);
      await pumpBand(tester, c);
      await c.startLog();
      for (var i = 0; i < 60; i++) {
        links.last.logLine(say(i));
      }
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Chat')));
      await tester.pump();
      await tester.pump();
      final pos = tester.widget<ListView>(find.byKey(const ValueKey<String>('rcon:chat-list'))).controller!.position;
      expect(pos.maxScrollExtent, greaterThan(100));
      expect(pos.pixels, pos.maxScrollExtent, reason: 'the newest line first');
      pos.jumpTo(0);
      await tester.pump();
      links.last.logLine(say(60));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(pos.pixels, 0, reason: 'reading old lines: a new message does not pull the list down');
      // back at the end the list follows again
      pos.jumpTo(pos.maxScrollExtent);
      await tester.pump();
      links.last.logLine(say(61));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(pos.pixels, pos.maxScrollExtent);
      await c.stopLog();
    });

    testWidgets('Log: a bad listen port is named as the log port, and no log starts', (tester) async {
      final c = await connected(tester, game: 'Half-Life (Steam)');
      await pumpBand(tester, c);
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Log')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey<String>('rcon:log-port')), '99999');
      await tester.tap(find.byKey(const ValueKey<String>('rcon:log')));
      await tester.pump();
      await tester.pump();
      expect(c.status, 'Log port: a number from 1 to 65535.');
      expect(c.statusBad, isTrue);
      expect(tester.widget<Label>(find.byKey(const ValueKey<String>('rcon:status'))).text, 'Log port: a number from 1 to 65535.');
      expect(links.last.logOn, isFalse);
    });

    testWidgets('Kick & Connect: the band\'s own callback comes before the shared hook', (tester) async {
      final hooked = <Object?>[];
      rconJoinRowHook = hooked.add;
      addTearDown(() => rconJoinRowHook = null);
      var own = 0;
      final c = await connected(tester);

      Future<void> kickFromMenu() async {
        await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
        await tester.pump();
        await tester.pump();
        await tester.tap(inBand(find.text('Ben')), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('rcon-menu:kick-connect')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('join-button:Kick & Connect')));
        await tester.pumpAndSettle();
      }

      await pumpBand(tester, c, onConnectServer: (_) => own++);
      await kickFromMenu();
      expect(links.last.sent, contains('clientkick 0'));
      expect(own, 1);
      expect(hooked, isEmpty);

      // without its own callback the hook gets the band's server
      await tester.pumpWidget(const SizedBox());
      await pumpBand(tester, c);
      await kickFromMenu();
      expect(own, 1);
      expect(hooked, <Object?>[c.row]);
    });
  });

  test('RconController pinned keeps connection across server selection and forgetSavedPassword clears secret', () async {
    final store = MemStore();
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (h, p, pw, set, {user = ''}) => FakeRcon(pw, set.protocol),
    );
    final a = ListRow(rec('Server A', '198.51.100.1', 27960, game: 'Quake 3 Arena'), query: const Endpoint('198.51.100.1', 27960));
    final b = ListRow(rec('Server B', '198.51.100.2', 27960, game: 'Quake 3 Arena'), query: const Endpoint('198.51.100.2', 27960));
    c
      ..follow(a)
      ..password = 'secret'
      ..remember = true;
    await c.connect();
    expect(c.connected, isTrue);
    expect(c.hasSavedPassword, isTrue);

    c.setPinned(true);
    c.follow(b);
    expect(c.connected, isTrue, reason: 'pinned RCON stays on Server A');
    expect(c.row?.address, '198.51.100.1:27960');

    c.forgetSavedPassword();
    expect(c.hasSavedPassword, isFalse);
    expect(c.remember, isFalse);
    expect(c.password, isEmpty);

    c.setPinned(false);
    c.follow(b);
    expect(c.connected, isFalse);
    expect(c.row?.address, '198.51.100.2:27960');
    c.dispose();
  });

  group('DPI scaling and long-locale overflow protection', () {
    const longLocales = <String, Map<String, String>>{
      'Greek': <String, String>{
        'Rcon': 'Rcon',
        'Password:': '\u039a\u03c9\u03b4\u03b9\u03ba\u03cc\u03c2 \u03c0\u03c1\u03cc\u03c3\u03b2\u03b1\u03c3\u03b7\u03c2:',
        'Remember': '\u0391\u03c0\u03bf\u03bc\u03bd\u03b7\u03bc\u03cc\u03bd\u03b5\u03c5\u03c3\u03b7',
        'Connect': '\u03a3\u03cd\u03bd\u03b4\u03b5\u03c3\u03b7',
        'Disconnect': '\u0391\u03c0\u03bf\u03c3\u03cd\u03bd\u03b4\u03b5\u03c3\u03b7',
        'Undock': '\u0391\u03c0\u03bf\u03c3\u03cd\u03bd\u03b4\u03b5\u03c3\u03b7 \u03c0\u03b1\u03c1\u03b1\u03b8\u03cd\u03c1\u03bf\u03c5',
        'Pin': '\u039a\u03b1\u03c1\u03c6\u03af\u03c4\u03c3\u03c9\u03bc\u03b1',
        'User:': '\u03a7\u03c1\u03ae\u03c3\u03c4\u03b7\u03c2:',
        'Port:': '\u0398\u03cd\u03c1\u03b1:',
        'Send': '\u0391\u03c0\u03bf\u03c3\u03c4\u03bf\u03bb\u03ae',
        'Start log': '\u0388\u03bd\u03b1\u03c1\u03be\u03b7 \u03ba\u03b1\u03c4\u03b1\u03b3\u03c1\u03b1\u03c6\u03ae\u03c2',
        'Stop log': '\u0394\u03b9\u03b1\u03ba\u03bf\u03c0\u03ae \u03ba\u03b1\u03c4\u03b1\u03b3\u03c1\u03b1\u03c6\u03ae\u03c2',
        'Connected': '\u03a3\u03c5\u03bd\u03b4\u03b5\u03b4\u03b5\u03bc\u03ad\u03bd\u03bf',
      },
      'German': <String, String>{
        'Password:': 'Passwort:',
        'Remember': 'Merken',
        'Connect': 'Verbinden',
        'Disconnect': 'Trennen',
        'Undock': 'Abdocken',
        'Pin': 'Anheften',
        'Send': 'Senden',
        'Start log': 'Log starten',
        'Stop log': 'Log stoppen',
      },
      'Russian': <String, String>{
        'Password:': '\u041f\u0430\u0440\u043e\u043b\u044c:',
        'Remember': '\u0417\u0430\u043f\u043e\u043c\u043d\u0438\u0442\u044c',
        'Connect': '\u041f\u043e\u0434\u043a\u043b\u044e\u0447\u0438\u0442\u044c\u0441\u044f',
        'Disconnect': '\u041e\u0442\u043a\u043b\u044e\u0447\u0438\u0442\u044c\u0441\u044f',
        'Undock': '\u041e\u0442\u043a\u0440\u0435\u043f\u0438\u0442\u044c',
        'Pin': '\u0417\u0430\u043a\u0440\u0435\u043f\u0438\u0442\u044c',
        'Send': '\u041e\u0442\u043f\u0440\u0430\u0432\u0438\u0442\u044c',
        'Start log': '\u041d\u0430\u0447\u0430\u0442\u044c \u043b\u043e\u0433',
        'Stop log': '\u041e\u0441\u0442\u0430\u043d\u043e\u0432\u0438\u0442\u044c \u043b\u043e\u0433',
      },
    };

    testWidgets('RconBandHeader renders with zero RenderFlex overflow at 1.0x, 1.5x, 2.0x in Greek/German/Russian', (tester) async {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      final pw = TextEditingController();
      final user = TextEditingController();
      final port = TextEditingController();
      addTearDown(() {
        pw.dispose();
        user.dispose();
        port.dispose();
      });

      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (h, p, pass, set, {user = ''}) => FakeRcon(pass, set.protocol),
      );
      addTearDown(c.dispose);
      final hlRow = ListRow(
        rec('Long Community Server Name EU #1', '198.51.100.77', 27015, game: 'Counter-Strike 1.6'),
        query: const Endpoint('198.51.100.77', 27015),
      );
      c
        ..follow(hlRow)
        ..password = 'secret';
      await c.connect();
      expect(c.connected, isTrue);

      addTearDown(tester.view.reset);
      for (final loc in longLocales.entries) {
        Lang.use(loc.key, loc.value);
        for (final scale in const <double>[1.0, 1.5, 2.0]) {
          for (final width in const <double>[1024, 800, 550, 480]) {
            tester.view.physicalSize = Size(width, 600);
            tester.view.devicePixelRatio = 1;
            await tester.pumpWidget(
              RehlswHost(
                key: ValueKey<String>('hdr:${loc.key}:$scale:$width'),
                child: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 600),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: width,
                      child: RconBandHeader(
                        controller: c,
                        pwController: pw,
                        userController: user,
                        portController: port,
                        omitStatus: false,
                        onCollapse: () {},
                        onConnect: () {},
                        onRememberChanged: (_) {},
                        onUndock: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'RconBandHeader overflow at ${loc.key} scale=$scale width=$width',
            );
            final headerEl = tester.element(find.byType(RconBandHeader));
            expect(MediaQuery.textScalerOf(headerEl).scale(1.0), closeTo(scale, 0.01));
            expect(tester.getSize(find.byType(RconBandHeader)).width, closeTo(width, 0.5));
            expect(find.byKey(const ValueKey<String>('rcon:connect')), findsOneWidget);
            expect(find.byKey(const ValueKey<String>('rcon:undock')), findsOneWidget);
          }
        }
      }

      // Full RconBand (header + workspace + tabs + console + populated Maps tab) at 800x600 and 1024x700 in Greek across 1.0x..2.0x.
      Lang.use('Greek', longLocales['Greek']!);
      await c.loadMaps();
      for (final scale in const <double>[1.0, 1.5, 2.0]) {
        for (final size in const <Size>[Size(1024, 700), Size(800, 600)]) {
          final bandW = size.width - 220;
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            RehlswHost(
              key: ValueKey<String>('band:Greek:$scale:${size.width}'),
              child: MediaQuery(
                data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: SizedBox(
                    width: bandW,
                    child: RconBand(controller: c, height: 240, onResize: (_) {}),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'RconBand overflow at Greek scale=$scale size=$size',
          );
          final bandEl = tester.element(find.byType(RconBand));
          expect(MediaQuery.textScalerOf(bandEl).scale(1.0), closeTo(scale, 0.01));
          expect(tester.getSize(find.byType(RconBand)).width, closeTo(bandW, 0.5));
          expect(find.byKey(const ValueKey<String>('rcon:connect')), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('rcon:undock')), findsOneWidget);
          // Switch to populated Maps tab and verify zero vertical/horizontal overflow at 2.0x.
          final mapsTab = find.byKey(const ValueKey<String>('rcon-tab:Maps'));
          await tester.ensureVisible(mapsTab);
          await tester.pump();
          await tester.tap(mapsTab);
          await tester.pump();
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'RconBand Maps tab overflow at Greek scale=$scale size=$size',
          );
        }
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('RconChatBottomBar renders with zero RenderFlex overflow at 480x320 across 1.0x, 1.5x, 2.0x in Greek', (tester) async {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      addTearDown(tester.view.reset);
      Lang.use('Greek', longLocales['Greek']!);
      final input = TextEditingController();
      final focus = FocusNode();
      addTearDown(() {
        input.dispose();
        focus.dispose();
      });

      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (h, p, pass, set, {user = ''}) => FakeRcon(pass, set.protocol),
      );
      addTearDown(c.dispose);
      final hlRow = ListRow(
        rec('HL Chat Server', '198.51.100.88', 27015, game: 'Counter-Strike 1.6'),
        query: const Endpoint('198.51.100.88', 27015),
      );
      c
        ..follow(hlRow)
        ..password = 'secret';
      await c.connect();
      await c.startLog();
      expect(c.logging, isTrue);

      for (final scale in const <double>[1.0, 1.5, 2.0]) {
        for (final width in const <double>[480, 640, 800]) {
          tester.view.physicalSize = Size(width, 320);
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            RehlswHost(
              key: ValueKey<String>('chat:Greek:$scale:$width'),
              child: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 320),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    height: 36,
                    child: RconChatBottomBar(
                      controller: c,
                      input: input,
                      focusNode: focus,
                      onSend: () {},
                      onToggleLog: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'RconChatBottomBar overflow at Greek scale=$scale width=$width',
          );
          final chatEl = tester.element(find.byType(RconChatBottomBar));
          expect(MediaQuery.textScalerOf(chatEl).scale(1.0), closeTo(scale, 0.01));
          expect(tester.getSize(find.byType(RconChatBottomBar)).width, closeTo(width, 0.5));
          expect(find.byKey(const ValueKey<String>('rcon:chat-send')), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('rcon:log')), findsOneWidget);
        }
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('RconWorkspace console search request from Log tab clears logTabActive and defers no-log diagnosis until Log tab reopens', (tester) async {
      var diagCalls = 0;
      final c = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (h, p, pass, set, {user = ''}) => FakeRcon(pass, set.protocol),
        noLogTimeout: const Duration(milliseconds: 50),
        firewallChecker: ({required int port, String protocol = 'udp'}) async {
          diagCalls++;
          return FirewallDiagnosis(
            status: FirewallStatus.blocked,
            backend: 'test',
            protocol: protocol,
            port: port,
            summary: 'blocked',
            allowCommand: '',
          );
        },
      );
      addTearDown(c.dispose);
      final hlRow = ListRow(
        rec('HL Diag Server', '192.168.1.89', 27015, game: 'Counter-Strike 1.6'),
        query: const Endpoint('192.168.1.89', 27015),
      );
      c
        ..follow(hlRow)
        ..password = 'secret';
      await c.connect();

      await tester.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 820,
            height: 360,
            child: RconWorkspace(controller: c),
          ),
        ),
      );
      await tester.pump();

      // Switch to Log tab (index 5): lazily starts live log and marks Log tab active.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Log')));
      await tester.pump();
      await tester.pump();
      expect(c.logging, isTrue);

      // Trigger Ctrl+Shift+F console search request while on Log tab: switches to Console (0)
      // and must clear logTabActive via onWorkspaceTabSelected(0).
      c.requestConsoleSearch();
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console')), findsOneWidget);

      // Let the 50ms no-log timer expire while viewing Console: diagnosis must stay deferred.
      await tester.pump(const Duration(milliseconds: 100));
      expect(diagCalls, 0);

      // Re-opening Log tab runs the deferred diagnosis once.
      await tester.tap(find.byKey(const ValueKey<String>('rcon-tab:Log')));
      await tester.pump();
      await tester.pump();
      expect(diagCalls, 1);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
