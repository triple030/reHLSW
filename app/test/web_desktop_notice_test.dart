// What the web version says about games only the desktop app can list: the notice in place of the rows, the mark in the
// game picker, and no traffic meter where nothing is sent. The desktop shows none of it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/host_caps.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show AppJoinUi;
import 'package:rehlsw/ui/servers/retro_modern.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/widgets/desktop_app.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show SkinIcon;
import 'package:rehlsw/web/web_join.dart' as web_join;
import 'package:rehlsw/web/web_links.dart' show webClassicFeeds;
import 'package:rehlsw/web/web_net.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

const String desktopGame = 'Xonotic';
const String home = 'https://github.com/triple030/reHLSW';
const String why =
    'Web browsers cannot send direct UDP queries to game servers. Download the Windows or Linux desktop app for live browsing, ping, RCON, and LAN.';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// The web version's own answer which games it cannot list.
WebNet webNet() {
  final clock = FakeClock();
  return WebNet(QueryEnv(catalog: catalog, net: FakeNetwork(clock), clock: clock), feedUrl: () => 'https://lists.example.org/v1', remoteBanlistEnabled: () => false);
}

/// A network without the rows of [q3] that tells the games as the web version does.
FakeNet pageNet() => FakeNet()..onDesktopOnly = webNet().desktopOnly;

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

void main() {
  late List<String> opened;

  setUp(() {
    opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() => openDesktopApp = before);
  });

  test('only games without a web feed and other than WARDOGS need the desktop app', () {
    final net = webNet();
    bool needs(String k) => net.desktopOnly(catalog.byKey(k));
    expect((needs('counterstrike16'), needs('wardogs'), needs('xonotic'), net.desktopOnly(null)), (false, false, true, false));
    for (final k in webClassicFeeds) {
      expect(needs(k), isFalse, reason: '$k uses static snapshot feed in Web Lite');
    }
    for (final g in catalog.games) {
      expect(net.desktopOnly(g), g.key != 'wardogs' && !net.canAsk(g), reason: g.key);
    }
  });

  testWidgets('the notice stands in place of the rows in every look', (t) async {
    for (final skin in <String>['reHLSW', 'Retro Dark', 'Retro Bright', '2003']) {
      final (m, _, _) = await pumpSkin(t, skin, net: pageNet(), game: false, setUp: (ui) => ui.setInfo(false));
      m.chooseGame(desktopGame);
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull, reason: skin);
      expect(m.listNeedsDesktop, isTrue);
      expect(find.byType(DesktopAppNotice), findsOneWidget, reason: skin);
      expect(find.text('$desktopGame requires the desktop app'), findsOneWidget, reason: skin);
      expect(find.text(why), findsOneWidget, reason: skin);
      expect(find.text('No servers match the filters.'), findsNothing, reason: skin);
      expect(key('desktop-notice:address'), findsNothing, reason: skin);
      await t.tap(key('desktop-notice:download'));
      await t.pump();
      expect(opened, <String>[home], reason: skin);
      opened.clear();
      final headline = t.widget<Text>(find.text('$desktopGame requires the desktop app')).style!;
      expect(headline.fontSize, skin == '2003' ? 13 : 16, reason: 'the largest pixel face has 13 px');
      final c = RehlswTheme.of(t.element(find.byType(DesktopAppNotice)));
      expect(contrast(headline.color!, c.content), greaterThan(4.5), reason: skin);
      expect(contrast(t.widget<Text>(find.text(why)).style!.color!, c.content), greaterThan(4.5), reason: skin);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }
  });

  testWidgets('a game with rows, or another tab, has no notice', (t) async {
    final net = q3Net();
    final (m, _, _) = await pumpSkin(t, 'reHLSW', net: net);
    expect(find.byType(DesktopAppNotice), findsNothing);
    net.onDesktopOnly = webNet().desktopOnly;
    m
      ..setTab(ServersTab.lists)
      ..touched();
    await t.pump();
    expect(m.view, isEmpty);
    expect((m.listNeedsDesktop, find.byType(DesktopAppNotice).evaluate().length), (false, 0));
    await settle(t);
  });

  testWidgets('the desktop shows its plain hint for an empty list', (t) async {
    await pumpSkin(t, 'reHLSW', net: FakeNet());
    expect(find.byType(DesktopAppNotice), findsNothing);
    expect(find.text('No servers match the filters.'), findsOneWidget);
    await settle(t);
  });

  testWidgets('short and narrow places scroll the notice, in the longest words too', (t) async {
    addTearDown(() => Lang.use('English', const <String, String>{}));
    await faces(t);
    for (final lang in <String>['English', 'German', 'Hungarian', 'Greek']) {
      if (lang != 'English') {
        Lang.use(lang, plat.Languages.parse(File('../data/lang/$lang.txt').readAsLinesSync()));
      }
      for (final size in const <Size>[Size(600, 400), Size(260, 120), Size(180, 60)]) {
        await t.pumpWidget(RehlswHost(child: SizedBox.fromSize(size: size, child: const DesktopAppNotice(game: 'Battlefield 1942', icon: 'battlefield1942'))));
        expect(t.takeException(), isNull, reason: '$lang $size');
        await t.ensureVisible(key('desktop-notice:download'));
        await t.pump();
        await t.tap(key('desktop-notice:download'));
        expect(opened, <String>[home], reason: '$lang $size');
        opened.clear();
      }
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('without a game the notice speaks of live queries', (t) async {
    await t.pumpWidget(const RehlswHost(child: SizedBox(width: 600, height: 400, child: DesktopAppNotice())));
    expect(find.text('Live server queries require the desktop app.'), findsOneWidget);
    expect(find.descendant(of: key('desktop-notice:headline'), matching: find.text('Live server queries require the desktop app.')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the mark of the picker holds the whole line of its text, and a star stands apart from it', (t) async {
    await faces(t);
    await t.pumpWidget(const RehlswHost(child: DesktopTag(color: Color(0xFFFFFFFF))));
    final tag = t.getRect(find.byType(DesktopTag)), text = t.getRect(find.text('Desktop'));
    expect(tag.height, 16);
    expect((text.top >= tag.top, text.bottom <= tag.bottom), (true, true), reason: '$text in $tag');
    await t.pumpWidget(const SizedBox());
    // a pinned game of the desktop app: mark, room, star
    final m = model(net: pageNet())..togglePin(desktopGame);
    await pumpApp(t, m);
    await t.tap(key('game-picker'));
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: key('game-picker-popup'), matching: find.byType(EditableText)), desktopGame);
    await t.pump();
    final row = key('popup:$desktopGame');
    final mark = t.getRect(find.descendant(of: row, matching: find.byType(DesktopTag)));
    final star = t.getRect(find.descendant(of: row, matching: find.byType(SkinIcon)).last);
    expect(star.left - mark.right, greaterThanOrEqualTo(4));
    expect((mark.top >= t.getRect(row).top, mark.bottom <= t.getRect(row).bottom), (true, true));
    expect(t.takeException(), isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('the picker marks the games of the desktop app, on the desktop none', (t) async {
    for (final page in const <bool>[true, false]) {
      final m = model(net: page ? pageNet() : FakeNet());
      await pumpApp(t, m);
      final before = m.pickerSections('');
      await t.tap(key('game-picker'));
      await t.pumpAndSettle();
      Future<int> marks(String game) async {
        await t.enterText(find.descendant(of: key('game-picker-popup'), matching: find.byType(EditableText)), game);
        await t.pump();
        return find.descendant(of: key('popup:$game'), matching: find.byType(DesktopTag)).evaluate().length;
      }

      expect(
        (await marks(desktopGame), await marks(q3), await marks('Half-Life (WON)'), await marks('Counter-Strike 1.6'), await marks('WARDOGS')),
        (page ? 1 : 0, 0, 0, 0, 0),
      );
      expect(<List<String>>[for (final p in m.pickerSections('')) p.$2], <List<String>>[for (final p in before) p.$2]);
      expect(t.takeException(), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }
  });

  testWidgets('connecting to a classic non-Steam server in Web Lite shows the desktop app dialog', (t) async {
    await faces(t);
    var copied = '';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = ((call.arguments as Map?)?['text'] as String?) ?? '';
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final (skin, gameKey, host, port, folder, action) in const <(String, String, String, int, String, String)>[
      ('reHLSW', 'halflife_won', '8.8.4.10', 27015, 'cstrike', 'open'),
      ('Retro Dark', 'quake3', '8.8.4.14', 27960, 'cpma', 'copy'),
      ('Retro Bright', 'ut99', '8.8.4.15', 7777, 'ut', 'close'),
      ('2003', 'halflife_won', '8.8.4.16', 27015, 'cstrike', 'close'),
    ]) {
      copied = '';
      final d = catalog.byKey(gameKey)!;
      final launcher = FakeLauncher();
      final (m, _, _) = await pumpSkin(t, skin, net: pageNet(), game: false, launcher: launcher, setUp: (ui) => ui.setInfo(false));
      final ctx = t.element(find.byType(ServersWindow));
      final join = web_join.JoinController(
        model: m,
        ui: AppJoinUi(() => ctx, iconOf: m.iconOf),
        launcher: launcher,
        store: MemStore(),
      );
      final row = ListRow(
        ServerRecord(
          name: 'Classic $gameKey',
          game: d.name,
          players: 8,
          max: 16,
          map: 'de_dust2',
          pingMs: 0,
          host: host,
          port: port,
          folder: folder,
        ),
        query: Endpoint(host, port),
      );
      final pending = join.connect(row);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '$skin $gameKey');
      expect(find.text('Starting ${d.name} requires the reHLSW desktop app.'), findsOneWidget, reason: '$skin $gameKey');
      expect(find.text('Only in the desktop app.'), findsNothing, reason: '$skin $gameKey');
      expect(find.text('$host:$port'), findsOneWidget, reason: '$skin $gameKey');
      expect(key('desktop-join:download'), findsOneWidget, reason: '$skin $gameKey');
      expect(key('desktop-join:open'), findsOneWidget, reason: '$skin $gameKey');
      expect(key('desktop-join:copy'), findsOneWidget, reason: '$skin $gameKey');
      expect(key('desktop-join:close'), findsOneWidget, reason: '$skin $gameKey');
      await t.tap(key('desktop-join:download'));
      await t.pump();
      expect(opened, <String>[desktopAppDownloadUrl], reason: '$skin $gameKey');
      opened.clear();
      if (action == 'open') {
        await t.tap(key('desktop-join:open'));
        await t.pumpAndSettle();
        final out = await pending;
        expect((out.kind, out.detail), ('url', 'rehlsw://join/$host:$port?game=$gameKey'));
        expect(launcher.opened, <String>['rehlsw://join/$host:$port?game=$gameKey']);
        expect(copied, '$host:$port');
        expect(m.note, 'Address copied. Opens in the reHLSW desktop app if installed.');
      } else if (action == 'copy') {
        await t.tap(key('desktop-join:copy'));
        await t.pumpAndSettle();
        final out = await pending;
        expect(out.kind, 'cancelled');
        expect(launcher.opened, isEmpty);
        expect(copied, '$host:$port');
        expect(m.note, 'Copied $host:$port');
      } else {
        await t.tap(key('desktop-join:close'));
        await t.pumpAndSettle();
        final out = await pending;
        expect(out.kind, 'cancelled');
        expect(launcher.opened, isEmpty);
      }
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }
  });

  testWidgets('desktop connect dialog reports clipboard failures honestly', (t) async {
    await faces(t);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'denied', message: 'clipboard blocked');
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final d = catalog.byKey('quake3')!;
    for (final action in const <String>['copy', 'open']) {
      final launcher = FakeLauncher();
      final (m, _, _) = await pumpSkin(t, 'reHLSW', net: pageNet(), game: false, launcher: launcher, setUp: (ui) => ui.setInfo(false));
      final ctx = t.element(find.byType(ServersWindow));
      final join = web_join.JoinController(
        model: m,
        ui: AppJoinUi(() => ctx, iconOf: m.iconOf),
        launcher: launcher,
        store: MemStore(),
      );
      final row = ListRow(
        ServerRecord(name: 'Q3 Arena', game: d.name, players: 4, max: 16, map: 'q3dm17', pingMs: 0, host: '8.8.4.14', port: 27960, folder: 'baseq3'),
        query: const Endpoint('8.8.4.14', 27960),
      );
      final pending = join.connect(row);
      await t.pumpAndSettle();
      await t.tap(key('desktop-join:$action'));
      await t.pumpAndSettle();
      final out = await pending;
      if (action == 'copy') {
        expect(out.kind, 'cancelled');
        expect(m.note, 'Could not copy 8.8.4.14:27960');
      } else {
        expect((out.kind, out.detail), ('url', 'rehlsw://join/8.8.4.14:27960?game=quake3'));
        expect(m.note, 'Requested 8.8.4.14:27960 in reHLSW. Copy the address manually if it did not open.');
      }
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }
  });

  testWidgets('no traffic meter where the host sends nothing', (t) async {
    expect(hostHasQueries, isTrue);
    await faces(t);
    t.view.physicalSize = const Size(1400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final meter = TrafficMeter(null);
    addTearDown(meter.dispose);
    for (final queries in const <bool>[true, false]) {
      await t.pumpWidget(
        RehlswHost(
          key: UniqueKey(),
          child: SizedBox(
            width: 1200,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                NavBar(selected: 1, onSelect: (_) {}, serversSub: '', traffic: meter, queries: queries),
                SizedBox(
                  height: 22,
                  child: Builder(builder: (context) => ModernShellLook(queries: queries).statusGround(context, users: 7, send: '0 B/s', receive: '0 B/s')),
                ),
              ],
            ),
          ),
        ),
      );
      final n = queries ? 1 : 0;
      expect((key('traffic').evaluate().length, find.text('Send:').evaluate().length, find.text('Receive:').evaluate().length), (n, n, n));
      expect((find.text('Players:').evaluate().length, key('nav:Settings').evaluate().length), (1, 1));
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('DesktopTag and DesktopAppNotice clear after refreshFeedIndex discovers a new game', (t) async {
    const gameName = 'Tribes Vengeance';
    const gameKey = 'tribesvengeance';
    final tv = catalog.byKey(gameKey)!;
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final now = DateTime.utc(2026, 12, 24);
    final web = WebNet(
      QueryEnv(catalog: catalog, net: net, clock: clock),
      feedUrl: () => 'https://lists.example.org/v1',
      remoteBanlistEnabled: () => false,
      feed: StaticFeed(QueryEnv(catalog: catalog, net: net, clock: clock), wallNow: () => now, transportUnpacks: true),
    );
    final idxBytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'v': staticFeedSchemaVersion,
          'updated': '2026-12-24T00:00:00Z',
          'games': <String, Object?>{
            gameKey: <String, Object?>{'count': 2},
          },
        }),
      ),
    );
    final tvBytes = Uint8List.fromList(
      utf8.encode(
        encodeStaticFeedJson(
          gameKey: gameKey,
          updated: now,
          rows: <ServerRecord>[
            ServerRecord(
              name: 'Tribes V Live',
              game: tv.name,
              players: 6,
              max: 16,
              map: 'MP-Emerald',
              pingMs: 0,
              host: '8.8.4.44',
              port: 7777,
            ),
          ],
        ),
      ),
    );
    net.webAll = (url, _) {
      if (url.endsWith('/index.json.gz')) return HttpAnswer(200, idxBytes);
      if (url.endsWith('/$gameKey.json.gz')) return HttpAnswer(200, tvBytes);
      return HttpAnswer(404, Uint8List(0));
    };

    final m = ServersModel(
      catalog: catalog,
      net: web,
      settings: plat.Settings()
        ..set('ui.density', 'compact')
        ..setBool('srv.hideDead', false),
      fs: plat.MemFs(),
      userDir: '/user',
      now: () => now,
    );
    addTearDown(m.dispose);
    m.chooseGame(gameName);
    await pumpApp(t, m);
    await t.pump();

    // Before refreshFeedIndex: DesktopAppNotice is shown and picker shows DesktopTag.
    expect(find.byType(DesktopAppNotice), findsOneWidget);
    await t.tap(key('game-picker'));
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: key('game-picker-popup'), matching: find.byType(EditableText)), gameName);
    await t.pump();
    expect(find.descendant(of: key('popup:$gameName'), matching: find.byType(DesktopTag)), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    // After refreshFeedIndex + touched + refreshAll: DesktopAppNotice and DesktopTag are gone.
    expect(await web.refreshFeedIndex(force: true), isTrue);
    m.touched();
    await m.refreshAll();
    await t.pumpAndSettle();

    expect(find.byType(DesktopAppNotice), findsNothing);
    expect(m.view.length, 1);
    await t.tap(key('game-picker'));
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: key('game-picker-popup'), matching: find.byType(EditableText)), gameName);
    await t.pump();
    expect(find.descendant(of: key('popup:$gameName'), matching: find.byType(DesktopTag)), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
}
