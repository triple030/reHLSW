// 12 R17b: the Rcon band of the Original looks is the old panel at its old places; every control acts.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show PxButton, PxCanvas;
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'skins_support.dart' show faces;
import 'support.dart';
import 'ux/ux_inventory.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  late List<FakeRcon> links;
  // the bans the next opened link answers with (null: the one of FakeRcon)
  List<RconBan>? bans;
  RconLink open(String host, int port, String pw, RconSet set, {String user = ''}) {
    final l = FakeRcon(pw, set.protocol);
    if (bans != null) {
      l.banList = bans!;
    }
    links.add(l);
    return l;
  }

  setUp(() {
    links = <FakeRcon>[];
    bans = null;
  });

  for (final look in const <String>['2003']) {
    Future<MemStore> start(WidgetTester t, {bool select = true, Size size = const Size(1080, 886)}) async {
      await faces(t);
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', look)
        ..set('ui.theme', '$look Original');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      if (select) {
        m.select(m.view.firstWhere((r) => r.rec.name == 'Server 1'));
      }
      final ui = UiSettings(m.settings)..setRcon(true);
      final store = MemStore();
      await pumpApp(t, m, ui: ui, store: store, rconOpen: open, size: size);
      await t.pump();
      return store;
    }

    Rect rect(WidgetTester t, String k) => t.getRect(key(k)).shift(-t.getTopLeft(find.byType(RconBand)));
    // the status in any build: the old pixel line, or the reHLSW label (R17b)
    String status(WidgetTester t) => switch (t.widget(key('rcon:status'))) {
      final OldText w => w.text,
      final Label w => w.text,
      _ => '',
    };
    Color? statusColor(WidgetTester t) => switch (t.widget(key('rcon:status'))) {
      final OldText w => w.color,
      final Label w => w.color,
      _ => null,
    };

    testWidgets('$look Original: the old panel at its places, 290 high, 3 px above the buttons (R17b)', (t) async {
      await start(t);
      final band = t.getRect(find.byType(RconBand));
      expect(band.height, 290);
      // 20 px in from the window (its title bar spans it)
      expect(band.left - t.getTopLeft(find.byType(TitleBar).first).dx, 20);
      final rconButton = t.getRect(find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Rcon'));
      expect(rconButton.top - band.bottom, 3);
      final w = band.width;
      expect(rect(t, 'rcon:password'), const Rect.fromLTWH(98, 2, 170, 22));
      expect(rect(t, 'rcon:connect'), const Rect.fromLTWH(276, 1, 86, 24));
      expect(rect(t, 'rcon:remember').topLeft, const Offset(372, 6));
      expect(rect(t, 'rcon-tab:Players'), const Rect.fromLTWH(78, 30, 78, 24));
      expect(rect(t, 'rcon:console-text'), Rect.fromLTWH(0, 62, w, 198));
      expect(rect(t, 'rcon:input'), Rect.fromLTWH(0, 264, w - 72, 22));
      expect(rect(t, 'rcon:send'), Rect.fromLTWH(w - 66, 263, 64, 24));
      // no reHLSW header: no band toggle, no server name
      expect(key('rcon:toggle'), findsNothing);
      expect(key('rcon:name'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: Connect, Remember, the console, Players with Kick, Maps, Bans act in the old panel (R17b)', (t) async {
      final store = await start(t);
      await t.enterText(key('rcon:password'), 'nope');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      expect(status(t), 'Wrong Rcon password.');
      expect(statusColor(t), OldInk.error);
      await t.tap(key('rcon:remember'));
      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      expect(status(t), 'Connected');
      expect(store.data['rconpw.198.51.100.2_27960'], 'secret');
      // the console: Send runs the typed command
      await t.enterText(key('rcon:input'), 'say hi');
      await t.tap(key('rcon:send'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.last, 'say hi');
      // Players: the table, a row chosen by a click, Kick asks first
      await t.tap(key('rcon-tab:Players'));
      await t.pump();
      await t.pump();
      final table = t.getTopLeft(find.byType(RconBand)) + const Offset(0, 62);
      await t.tapAt(table + const Offset(40, 19 + 17 + 8));
      await t.pump();
      links.last.sent.clear();
      await t.tap(key('rcon:kick'));
      await t.pump();
      expect(key('join-dialog:Kick player'), findsOneWidget);
      await t.tap(key('join-button:Kick'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'clientkick 2');
      // Maps: a click chooses, Change Level asks
      await t.tap(key('rcon-tab:Maps'));
      await t.pump();
      await t.pump();
      await t.tapAt(t.getTopLeft(find.byType(RconBand)) + const Offset(180 + 20, 62 + 2 + 8));
      await t.pump(const Duration(milliseconds: 600));
      links.last.sent.clear();
      await t.tap(key('rcon:change'));
      await t.pump();
      expect(key('join-dialog:Change level'), findsOneWidget);
      await t.tap(key('join-button:Change level'));
      await t.pump();
      await t.pump();
      expect(links.last.sent, ['map q3dm17']);
      // Bans: the row, Unban asks
      await t.tap(key('rcon-tab:Bans'));
      await t.pump();
      await t.pump();
      await t.tapAt(table + const Offset(40, 19 + 8));
      await t.pump();
      links.last.sent.clear();
      await t.tap(key('rcon:unban'));
      await t.pump();
      await t.tap(key('join-button:Unban'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'removeip 192.0.2.99');
      // Quake 3 sends no log: Start log cannot act
      await t.tap(key('rcon-tab:Log'));
      await t.pump();
      expect((t.widget(key('rcon:log')) as dynamic).onTap, isNull);
      // Disconnect
      await t.tap(key('rcon:connect'));
      await t.pump();
      expect(find.byWidgetPredicate((w) => w is OldText && w.text == 'Connected'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: a click on a table title sorts (numbers by value), again turns it; a row keeps its player (R25)', (t) async {
      await start(t);
      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      await t.tap(key('rcon-tab:Players'));
      await t.pump();
      await t.pump();
      final band = t.getRect(find.byType(RconBand));
      final table = band.topLeft + const Offset(0, 62);
      // the Ping title: 8 px in at 58 % of the table (the band less 120)
      final ping = table + Offset(8 + ((band.width - 120) * 0.58).floorToDouble() + 10, 9);
      await t.tapAt(ping);
      await t.pump();
      await t.tapAt(ping);
      await t.pump();
      // highest ping first: Hex (52) before Ben (28)
      await t.tapAt(table + const Offset(40, 19 + 8));
      await t.pump();
      links.last.sent.clear();
      await t.tap(key('rcon:kick'));
      await t.pump();
      await t.tap(key('join-button:Kick'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'clientkick 2');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: console Copy line and Remember Forget saved password act cleanly', (t) async {
      final store = await start(t);
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      await t.tap(key('rcon:remember'));
      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      expect(store.data['rconpw.198.51.100.2_27960'], 'secret');

      // Right-click first line of Classic console -> Copy line copies that line.
      final logTopLeft = t.getTopLeft(key('rcon:console-text'));
      await t.tapAt(logTopLeft + const Offset(20, 8), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      final consoleMenu = uxInventory(t).menus.single;
      expect(consoleMenu.entries.map((e) => e.label).toList(), <String?>['Copy line', 'Copy all', 'Clear']);
      consoleMenu.entries.first.onTap!();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(copied, '> status');

      // Right-click Remember -> Forget saved password clears store and field.
      await t.tap(key('rcon:remember'), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      final remMenu = uxInventory(t).menus.single;
      expect(remMenu.entries.map((e) => e.label).toList(), <String?>['Forget saved password']);
      remMenu.entries.single.onTap!();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(store.data.containsKey('rconpw.198.51.100.2_27960'), isFalse);
      final edit = find.descendant(of: key('rcon:password'), matching: find.byType(EditableText));
      expect(t.widget<EditableText>(edit).controller.text, '');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: Enter in the password field connects and never disconnects; Connect is off without a server', (t) async {
      await start(t);
      expect((t.widget(key('rcon:connect')) as dynamic).onTap, isNotNull);
      await t.enterText(key('rcon:password'), 'secret');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.pump();
      expect(status(t), 'Connected');
      expect(links, hasLength(1));
      await t.enterText(key('rcon:password'), 'secret');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.pump();
      expect(status(t), 'Connected', reason: 'Enter is no Disconnect');
      expect((t.widget(key('rcon:connect')) as dynamic).label, 'Disconnect');
      expect(links, hasLength(1));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: no server chosen: Connect is off and Enter connects nothing', (t) async {
      await start(t, select: false);
      expect(status(t), 'Choose a server in the list.');
      expect((t.widget(key('rcon:connect')) as dynamic).onTap, isNull);
      await t.enterText(key('rcon:password'), 'secret');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(links, isEmpty);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: Bans marks the row of the filtered list; a filter that hides the chosen ban or map takes the choice', (t) async {
      bans = const <RconBan>[RconBan('IP', '192.0.2.99', ''), RconBan('IP', '198.51.100.7', ''), RconBan('IP', '203.0.113.5', '')];
      await start(t);
      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      await t.tap(key('rcon-tab:Bans'));
      await t.pump();
      await t.pump();
      final table = t.getTopLeft(find.byType(RconBand)) + const Offset(0, 62);
      int marked() => (t.widget(key('rcon:old-table-bans')) as dynamic).selected as int;
      List<String> shown() => [for (final r in (t.widget(key('rcon:old-table-bans')) as dynamic).rows as List<List<String>>) r[1]];
      VoidCallback? unban() => (t.widget(key('rcon:unban')) as dynamic).onTap as VoidCallback?;

      // the third ban; the filter leaves it alone in the list: it is row 0 there
      await t.tapAt(table + const Offset(40, 19 + 2 * 17 + 8));
      await t.pump();
      expect(marked(), 2);
      await t.enterText(key('rcon:bans-filter'), '203');
      await t.pump();
      expect(shown(), ['203.0.113.5']);
      expect(marked(), 0);
      links.last.sent.clear();
      await t.tap(key('rcon:unban'));
      await t.pump();
      await t.tap(key('join-button:Unban'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'removeip 203.0.113.5');
      links.last.sent.clear();

      // the first ban chosen, then a filter that hides it: no row is marked (not the first of the filtered list) and
      // Unban is off
      await t.enterText(key('rcon:bans-filter'), '');
      await t.pump();
      await t.tapAt(table + const Offset(40, 19 + 8));
      await t.pump();
      expect(marked(), 0);
      await t.enterText(key('rcon:bans-filter'), '198');
      await t.pump();
      expect(shown(), ['198.51.100.7']);
      expect(marked(), -1);
      expect(unban(), isNull);
      await t.enterText(key('rcon:bans-filter'), '');
      await t.pump();
      expect(marked(), -1, reason: 'the choice is gone, not parked');
      expect(unban(), isNull);
      expect(links.last.sent, isEmpty);

      // Maps: the chosen map hidden by the filter: Change Level is off
      await t.tap(key('rcon-tab:Maps'));
      await t.pump();
      await t.pump();
      await t.tapAt(t.getTopLeft(find.byType(RconBand)) + const Offset(180 + 20, 62 + 2 + 8));
      await t.pump(const Duration(milliseconds: 600));
      expect((t.widget(key('rcon:change')) as dynamic).onTap, isNotNull);
      await t.enterText(key('rcon:maps-filter'), 'q3t*');
      await t.pump();
      expect((t.widget(key('rcon:change')) as dynamic).onTap, isNull);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: console search closes on Escape and narrow window keeps actions via overflow menu', (t) async {
      await start(t, size: const Size(760, 886));
      // Narrow window hides the wide 4-button row and exposes the compact overflow button.
      expect(key('rcon:console-more'), findsOneWidget);
      await t.tap(key('rcon:console-more'));
      await t.pumpAndSettle();
      final menu = uxInventory(t).menus.single;
      expect(menu.entries.map((e) => e.label).toList(), <String?>['Find', 'Complete', 'History', 'Undock']);
      // Open Find from the overflow menu.
      await t.tap(key('rcon:console-find-btn'));
      await t.pumpAndSettle();
      expect(key('rcon:console-search'), findsOneWidget);

      // Pressing Escape dismisses the 2003 console search bar.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(key('rcon:console-search'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: header measures translated Rcon password and Connect/Disconnect dynamically', (t) async {
      Lang.use('Hungarian', const <String, String>{
        'Rcon password': 'RCON jelszo megadasa',
        'Connect': 'Csatlakozas most',
        'Disconnect': 'Kapcsolat bontasa',
      });
      addTearDown(() => Lang.use('English', const <String, String>{}));

      await start(t);
      final pwRect = rect(t, 'rcon:password');
      final connRect = rect(t, 'rcon:connect');
      final remRect = rect(t, 'rcon:remember');
      expect(pwRect.left, greaterThan(98));
      expect(connRect.left, greaterThanOrEqualTo(pwRect.right + 8));
      expect(connRect.width, greaterThan(86));
      expect(remRect.left, greaterThanOrEqualTo(connRect.right + 10));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: live language switch updates _OldTabs PxCanvas signature immediately', (t) async {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      await start(t);
      final tabsStack = find.ancestor(of: key('rcon-tab:Players'), matching: find.byType(Stack)).first;
      PxCanvas tabsCanvas() => t.widget<PxCanvas>(find.descendant(of: tabsStack, matching: find.byType(PxCanvas)).first);

      final before = tabsCanvas().sig;
      Lang.use('German', const <String, String>{'Players': 'Spieler'});
      await t.pump();
      expect(tabsCanvas().sig, isNot(equals(before)));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: Chat tab has compact rcon:log button, checks canLog/logging, bypasses ^1 nameRuns, and exposes Copy SteamID', (t) async {
      await faces(t);
      const hl = 'Half-Life (Steam)';
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{
        hl: <ServerRecord>[rec('HL Server', '198.51.100.40', 27015, game: hl)],
      }));
      m.settings
        ..set('ui.skin', look)
        ..set('ui.theme', '$look Original');
      m.chooseGame(hl);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      m.select(m.view.first);
      final ui = UiSettings(m.settings)..setRcon(true);
      await pumpApp(t, m, ui: ui, store: MemStore(), rconOpen: open);
      await t.pump();

      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();

      await t.tap(key('rcon-tab:Chat'));
      await t.pump();
      // Compact rcon:log button sits beside Send on the Chat tab.
      expect(key('rcon:log'), findsOneWidget);
      expect(key('rcon:chat-send'), findsOneWidget);
      expect((t.widget(key('rcon:log')) as dynamic).label, 'Start log');

      await t.tap(key('rcon:log'));
      await t.pump();
      await t.pump();
      expect(links.last.logOn, isTrue);
      expect((t.widget(key('rcon:log')) as dynamic).label, 'Stop log');

      // Emit a chat line containing ^1 color code and a real SteamID.
      links.last.logLine('L 12/29/2026 - 20:10:00: "Alice<1><STEAM_0:1:777><CT>" say "^1red attempt"');
      await t.pump(const Duration(milliseconds: 100));

      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });

      // Right-click chat line: Copy line preserves literal ^1 (nameRuns bypassed), and Copy SteamID is shown.
      final chatTopLeft = t.getTopLeft(key('rcon:chat-list'));
      await t.tapAt(chatTopLeft + const Offset(20, 8), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      final menu = uxInventory(t).menus.single;
      expect(menu.entries.map((e) => e.label).toList(), <String?>['Copy line', 'Copy SteamID', 'Copy all', 'Clear']);
      menu.entries[0].onTap!();
      expect(copied, contains('^1red attempt'));
      menu.entries[1].onTap!();
      expect(copied, 'STEAM_0:1:777');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: Actions button appears when connected, fits at narrow width, and Restart Map shows Command preview', (t) async {
      await start(t, size: const Size(820, 886));
      expect(key('rcon:actions-btn'), findsNothing);
      await t.enterText(key('rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      expect(key('rcon:actions-btn'), findsOneWidget);

      await t.tap(key('rcon:actions-btn'));
      await t.pumpAndSettle();
      final actionsMenu = uxInventory(t).menus.single;
      expect(actionsMenu.entries.map((e) => e.label), containsAll(<String>['Server Password...', 'Restart Map']));
      actionsMenu.entries.firstWhere((e) => e.label == 'Restart Map').onTap!();
      await t.pumpAndSettle();
      expect(key('rcon-confirm:command-preview'), findsOneWidget);
      await t.tap(key('join-button:Restart Map'));
      await t.pumpAndSettle();
      expect(links.last.sent, contains('map_restart'));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('$look Original: console toolbar buttons measure translated widths without clipping across wide and narrow widths', (t) async {
      const locales = <String, Map<String, String>>{
        'Greek': <String, String>{
          'Actions': '\u0395\u03bd\u03ad\u03c1\u03b3\u03b5\u03b9\u03b5\u03c2',
          'Find': '\u0395\u03cd\u03c1\u03b5\u03c3\u03b7',
          'Complete': '\u03a3\u03c5\u03bc\u03c0\u03bb\u03ae\u03c1\u03c9\u03c3\u03b7',
          'History': '\u0399\u03c3\u03c4\u03bf\u03c1\u03b9\u03ba\u03cc',
          'Undock': '\u0391\u03c0\u03bf\u03c3\u03cd\u03bd\u03b4\u03b5\u03c3\u03b7 \u03c0\u03b1\u03c1\u03b1\u03b8\u03cd\u03c1\u03bf\u03c5',
          'Log': '\u0391\u03c1\u03c7\u03b5\u03af\u03bf \u03ba\u03b1\u03c4\u03b1\u03b3\u03c1\u03b1\u03c6\u03ae\u03c2',
        },
        'German': <String, String>{
          'Actions': 'Aktionen',
          'Find': 'Suchen',
          'Complete': 'Vervollst\u00e4ndigen',
          'History': 'Verlauf',
          'Undock': 'Abdocken',
        },
        'Hungarian': <String, String>{
          'Actions': 'M\u0171veletek',
          'Find': 'Keres\u00e9s',
          'Complete': 'Kieg\u00e9sz\u00edt\u00e9s',
          'History': 'El\u0151zm\u00e9nyek',
          'Undock': 'Lev\u00e1laszt\u00e1s',
        },
      };
      addTearDown(() => Lang.use('English', const <String, String>{}));

      for (final entry in locales.entries) {
        Lang.use(entry.key, entry.value);
        // Wide viewport: all 5 console toolbar buttons shown side by side with measured non-clipping widths.
        await t.pumpWidget(const SizedBox());
        await start(t, size: const Size(1400, 886));
        await t.enterText(key('rcon:password'), 'secret');
        await t.tap(key('rcon:connect'));
        await t.pump();
        await t.pump();
        expect(t.takeException(), isNull, reason: '${entry.key} wide');

        final btnPairs = <(String, String, double)>[
          ('rcon:actions-btn', 'Actions', 66),
          ('rcon:console-find-btn', 'Find', 56),
          ('rcon:complete', 'Complete', 72),
          ('rcon:history', 'History', 64),
          ('rcon:undock', 'Undock', 64),
        ];
        final rects = <Rect>[];
        for (final (btnKey, label, minW) in btnPairs) {
          final r = rect(t, btnKey);
          expect(
            r.width,
            greaterThanOrEqualTo(PxButton.widthOf(label, minWidth: minW)),
            reason: '${entry.key} $label must not clip',
          );
          rects.add(r);
        }
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right), reason: '${entry.key} button $i overlap');
        }
        final bandW = t.getSize(find.byType(RconBand)).width;
        expect(rects.last.right, lessThanOrEqualTo(bandW + 0.5), reason: '${entry.key} right bound');

        // Narrow viewports: overflow menu keeps controls reachable without overlap or exceptions.
        for (final narrowW in const <double>[760, 480]) {
          await t.pumpWidget(const SizedBox());
          await start(t, size: Size(narrowW, 886));
          await t.enterText(key('rcon:password'), 'secret');
          await t.tap(key('rcon:connect'));
          await t.pump();
          await t.pump();
          expect(t.takeException(), isNull, reason: '${entry.key} narrow $narrowW');
          expect(key('rcon:console-more'), findsOneWidget, reason: '${entry.key} narrow $narrowW more button');
        }
      }
      await t.pump(const Duration(seconds: 1));
    });
  }
}
