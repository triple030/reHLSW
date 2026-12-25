// 12 R17 to R26, R17b, 13 S56a, S100, 06 S0: the Rcon band acts the same in reHLSW, the three Original looks and the four themes of
// reHLSW Retro: sign in, saved password opt in, every tab, Kick and Ban ask first, console history, live log, keyboard,
// and at the smallest window the list keeps five rows and no band control is cut, covered or overlapping.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show PxButton;
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/field.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show shadowMargins;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'keyboard_windows_test.dart' show keyTarget, nameOf;
import 'rcon_band_test.dart' show FakeRcon;
import 'servers_layout_test.dart' show smallest;
import 'skins_support.dart';
import 'support.dart';
import 'ux/ux_inventory.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));
Finder inBand(Finder f) => find.descendant(of: find.byType(RconBand), matching: f);

/// The status line of the band in any skin.
String status(WidgetTester t) {
  final f = key('rcon:status');
  if (f.evaluate().isEmpty) {
    return '';
  }
  final w = t.widget(f);
  return w is Label ? w.text : (w is OldText ? w.text : '');
}

/// A dialog line matching [s] (whole) in any skin (text widgets, or the pixel lines of the Original looks).
Finder says(String s) {
  final re = RegExp('^$s\$');
  bool fits(String? x) => x != null && x.split('\n').any(re.hasMatch);
  return find.byWidgetPredicate(
    (w) => (w is Text && fits(w.data ?? w.textSpan?.toPlainText())) || (w is RichText && fits(w.text.toPlainText())) || (w is OldLines && fits(w.text)) || (w is OldText && fits(w.text)),
  );
}

/// The label of the band's Connect button in any skin.
String connectLabel(WidgetTester t) => switch (t.widget(key('rcon:connect'))) {
  final SkinButton b => b.label ?? '',
  final OldButton b => b.label,
  final PxButton b => b.label,
  _ => '',
};

/// The click of a band button in any skin (null: shown off).
VoidCallback? onTapOf(WidgetTester t, String k) => switch (t.widget(key(k))) {
  final SkinButton b => b.onTap,
  final OldButton b => b.onTap,
  final PxButton b => b.onTap,
  _ => null,
};

/// The lines the console or log widget shows (reHLSW RconText, the old panel's log).
List<String> linesOf(WidgetTester t, String k) => List<String>.of((t.widget(key(k)) as dynamic).lines as List<String>);

void main() {
  late List<FakeRcon> links;
  RconLink open(String host, int port, String pw, RconSet set, {String user = ''}) {
    final l = FakeRcon(pw, set.protocol);
    links.add(l);
    return l;
  }

  setUp(() => links = <FakeRcon>[]);

  for (final skin in everySkin) {
    Future<(MemStore, UiSettings)> start(WidgetTester t, {MemStore? store, Size size = const Size(1300, 1000), FakeNet? net, String? game}) async {
      final s = store ?? MemStore();
      final (m, ui, _) = await pumpSkin(t, skin, size: size, store: s, rconOpen: open, net: net, game: game == null, setUp: (ui) => ui..setInfo(false)..setRcon(true));
      if (game != null) {
        m.chooseGame(game);
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      m.select(m.view[game == null ? 1 : 0]);
      await t.pump();
      await t.pump();
      return (s, ui);
    }

    Future<void> signIn(WidgetTester t, String pw) async {
      await t.enterText(key('rcon:password'), pw);
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
    }

    Future<void> openTab(WidgetTester t, String name) async {
      await t.tap(key('rcon-tab:$name'));
      await t.pump();
      await t.pump();
    }

    /// Chooses row [i] (its text [text]) of the tab's table: reHLSW by its text, the old panel at its row.
    Future<void> pickRow(WidgetTester t, int i, String text, {bool maps = false}) async {
      if (!isClassic(skin)) {
        await t.tap(inBand(find.text(text)));
      } else {
        final band = t.getTopLeft(find.byType(RconBand));
        await t.tapAt(band + (maps ? Offset(180 + 20, 62 + 2 + 17.0 * i + 8) : Offset(40, 62 + 19 + 17.0 * i + 8)));
      }
      await t.pump(const Duration(milliseconds: 600));
    }

    testWidgets('$skin: a wrong password says so, the right one connects; Remember off stores nothing, on stores it (R17, R18)', (t) async {
      final (store, _) = await start(t);
      expect(connectLabel(t), 'Connect');
      // the password field is masked
      expect(t.widget<EditableText>(find.descendant(of: key('rcon:password'), matching: find.byType(EditableText))).obscureText, isTrue);
      await signIn(t, 'nope');
      expect(status(t), 'Wrong Rcon password.');
      expect(connectLabel(t), 'Connect');
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      expect(connectLabel(t), 'Disconnect');
      expect(store.data.keys.where((k) => k.startsWith('rconpw.')), isEmpty, reason: 'Remember is off');
      // the console shows the command, never the password
      final text = linesOf(t, 'rcon:console-text').join('\n');
      expect(text, contains('> status'));
      expect(text, isNot(contains('secret')));
      await t.tap(key('rcon:connect'));
      await t.pump();
      expect(connectLabel(t), 'Connect');
      await t.tap(key('rcon:remember'));
      await t.pump();
      await signIn(t, 'secret');
      expect(store.data['rconpw.198.51.100.2_27960'], 'secret');
      await settle(t);
    });

    // the Original looks keep the old panel's empty console (pixel oracle)
    if (!isClassic(skin)) {
      testWidgets('$skin: an empty console before a connect says what to do (12 R18a)', (t) async {
        await start(t);
        expect(find.descendant(of: key('rcon:console'), matching: find.text('Connect to send commands.')), findsOneWidget, reason: skin);
        await signIn(t, 'secret');
        expect(find.text('Connect to send commands.'), findsNothing);
        expect(linesOf(t, 'rcon:console-text'), isNotEmpty);
        await settle(t);
      });

      testWidgets('$skin: Password, Remember and Connect follow the server at the left, not at the right edge (12 R17d)', (t) async {
        await start(t);
        final band = t.getRect(find.byType(RconBand));
        final address = t.getRect(inBand(find.text('198.51.100.2:27960'))).right;
        final pw = t.getRect(key('rcon:password'));
        final connect = t.getRect(key('rcon:connect'));
        expect(pw.left - address, inInclusiveRange(24, 100), reason: 'the login part 24 px after the address and its label');
        expect(band.right - connect.right, greaterThan(300), reason: 'Connect follows the row, not the right edge');
        await settle(t);
      });
    }

    testWidgets('$skin: the command line takes no typing until connected and is off again after Disconnect (12 R18b)', (t) async {
      await start(t);
      final edit = find.descendant(of: key('rcon:input'), matching: find.byType(EditableText));
      expect(t.widget<EditableText>(edit).readOnly, isTrue, reason: '$skin: before the connect');
      await signIn(t, 'secret');
      expect(t.widget<EditableText>(edit).readOnly, isFalse, reason: '$skin: connected');
      await t.tap(key('rcon:connect'));
      await t.pump();
      expect(t.widget<EditableText>(edit).readOnly, isTrue, reason: '$skin: after Disconnect');
      await settle(t);
    });

    testWidgets('$skin: a right click on the console opens Copy all and Clear (12 R31a)', (t) async {
      await start(t);
      await signIn(t, 'secret');
      final at = t.getCenter(key('rcon:console-text'));
      final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
      await g.up();
      await g.removePointer();
      await t.pump();
      expect(<List<String?>>[for (final m in uxInventory(t).menus) <String?>[for (final e in m.entries) e.label]], <List<String?>>[
        <String?>['Copy line', 'Copy all', 'Clear'],
      ], reason: skin);
      await settle(t);
    });

    testWidgets('$skin: console Enter and Send run the command, Up and Down walk the history, the field is cleared (R18)', (t) async {
      await start(t);
      await signIn(t, 'secret');
      final input = key('rcon:input');
      await t.enterText(input, 'g_gravity 800');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.pump();
      expect(links.last.sent.last, 'g_gravity 800');
      await t.enterText(input, 'say hi');
      await t.tap(key('rcon:send'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.last, 'say hi');
      final edit = find.descendant(of: input, matching: find.byType(EditableText));
      expect(t.widget<EditableText>(edit).controller.text, '');
      await t.tap(input);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(t.widget<EditableText>(edit).controller.text, 'say hi');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(t.widget<EditableText>(edit).controller.text, 'g_gravity 800');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(t.widget<EditableText>(edit).controller.text, 'say hi');
      await settle(t);
    });

    testWidgets('$skin: Players Kick and Ban ask first and Cancel sends nothing; Maps and Bans ask; every tab opens (R19 to R23)', (t) async {
      await start(t);
      // not connected: the tables say so, the buttons are off
      await openTab(t, 'Players');
      expect(onTapOf(t, 'rcon:kick'), isNull);
      await openTab(t, 'Console');
      await signIn(t, 'secret');
      await openTab(t, 'Players');
      await pickRow(t, 1, 'Hex');
      links.last.sent.clear();
      await t.tap(key('rcon:kick'));
      await t.pump();
      expect(says(r'Kick Hex from Server 1\?'), findsWidgets);
      await t.tap(key('join-button:Cancel'));
      await t.pump();
      await t.pump();
      expect(links.last.sent, isEmpty);
      await t.tap(key('rcon:kick'));
      await t.pump();
      await t.tap(key('join-button:Kick'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'clientkick 2');
      links.last.sent.clear();
      await pickRow(t, 1, 'Hex');
      await t.enterText(key('rcon:minutes'), '30');
      await t.tap(key('rcon:ban'));
      await t.pump();
      expect(says(r'Ban Hex for 30 minutes\?'), findsWidgets);
      await t.tap(key('join-button:Cancel'));
      await t.pump();
      await t.pump();
      expect(links.last.sent, isEmpty);
      await t.tap(key('rcon:ban'));
      await t.pump();
      await t.tap(key('join-button:Ban'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'addip 203.0.113.63');
      // Maps: a click chooses, Change Level asks
      await openTab(t, 'Maps');
      await pickRow(t, 0, 'q3dm17', maps: true);
      links.last.sent.clear();
      await t.tap(key('rcon:change'));
      await t.pump();
      expect(says(r'Change the level of Server 1( new)? to q3dm17\?'), findsWidgets);
      await t.tap(key('join-button:Cancel'));
      await t.pump();
      await t.pump();
      expect(links.last.sent, isEmpty);
      // Bans: Unban asks
      await openTab(t, 'Bans');
      await pickRow(t, 0, '192.0.2.99');
      links.last.sent.clear();
      await t.tap(key('rcon:unban'));
      await t.pump();
      expect(says(r'Lift the ban of 192\.0\.2\.99\?'), findsWidgets);
      await t.tap(key('join-button:Unban'));
      await t.pump();
      await t.pump();
      expect(links.last.sent.first, 'removeip 192.0.2.99');
      // Log and Stats of a Quake 3 server: no live log
      await openTab(t, 'Log');
      expect(onTapOf(t, 'rcon:log'), isNull);
      await openTab(t, 'Stats');
      expect(onTapOf(t, 'rcon:csv'), isNull);
      await settle(t);
    });

    testWidgets('$skin: the live log of a Half-Life server: Start log, lines come in, Stop log (R26)', (t) async {
      const hl = 'Half-Life (Steam)';
      await start(t, net: FakeNet(internet: <String, List<ServerRecord>>{hl: <ServerRecord>[rec('Retro CS Night', '198.51.100.40', 27015, game: hl)]}), game: hl);
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      await openTab(t, 'Log');
      expect(onTapOf(t, 'rcon:log'), isNotNull);
      await t.tap(key('rcon:log'));
      await t.pump();
      await t.pump();
      expect(links.last.logOn, isTrue);
      links.last.logLine('L 12/01/2026 - 20:00:00: "Ben<2><STEAM_0:1:1><CT>" say "hello log"');
      await t.pump();
      await t.pump();
      expect(linesOf(t, 'rcon:log-text').join('\n'), contains('hello log'));
      await t.tap(key('rcon:log'));
      await t.pump();
      await t.pump();
      expect(links.last.logOn, isFalse);
      await settle(t);
    });

    for (final more in const <double>[0, 20, 40, 80]) {
      testWidgets('$skin: smallest window + $more px with the band open: the list keeps its titles and five whole rows (06 S0, 13 S97n)', (t) async {
        final view = Size(smallest(skin).width + 80, smallest(skin).height + 84 + more);
        await start(t, size: view);
        final list = t.getRect(find.byType(ServerList));
        final listBox = t.renderObject(find.byType(ServerList));
        var seen = 0;
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('row:')).evaluate()) {
          final ro = e.renderObject;
          if (ro is! RenderBox || !ro.hasSize) {
            continue;
          }
          final r = ro.localToGlobal(Offset.zero) & ro.size;
          // the row's first and last pixel line reach the list (not cut by its rows area, not under the band)
          bool hits(Offset p) => t.hitTestOnBinding(p).path.any((h) => h.target is RenderObject && _under(h.target as RenderObject, listBox));
          if (r.top >= list.top && r.bottom <= list.bottom + 0.5 && hits(Offset(r.left + 40, r.top + 0.5)) && hits(Offset(r.left + 40, r.bottom - 0.5))) {
            seen++;
          }
        }
        // 2005 and 2007: the band never under 220 px of room (210 high, the old panel's controls): then four rows
        final floor = (skin == '2005' || skin == '2007') && t.getSize(find.byType(RconBand)).height <= 210;
        expect(seen, greaterThanOrEqualTo(floor ? 4 : 5), reason: '$skin: rows whole on the screen above the band');
        await settle(t);
      });
    }

    for (final tab in rconTabs) {
      testWidgets('$skin, smallest window, $tab tab: every band control seen, reachable, alone, inside the band', (t) async {
        final view = Size(smallest(skin).width + 80, smallest(skin).height + 84);
        await start(t, size: view);
        await signIn(t, 'secret');
        await openTab(t, tab);
        final win = Rect.fromLTRB(shadowMargins.left, shadowMargins.top, view.width - shadowMargins.right, view.height - shadowMargins.bottom);
        final band = t.getRect(find.byType(RconBand));
        final boxes = <(String, Rect)>[];
        final problems = <String>[];
        for (final e in find
            .descendant(
              of: find.byType(RconBand),
              matching: find.byWidgetPredicate((w) => w is SkinButton || w is OldButton || w is PxButton || w is SkinField || w is CheckLabel || (w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('rcon-tab:'))),
            )
            .evaluate()) {
          final ro = e.renderObject;
          if (ro is! RenderBox || !ro.hasSize) {
            continue;
          }
          final r = ro.localToGlobal(Offset.zero) & ro.size;
          final n = e.widget is CheckLabel ? 'check ${(e.widget as CheckLabel).label}' : '${e.widget.key ?? e.widget.runtimeType}';
          if (!win.inflate(0.5).contains(r.topLeft) || !win.inflate(0.5).contains(r.bottomRight)) {
            problems.add('$n out of the window $r');
          }
          if (!band.inflate(0.5).contains(r.topLeft) || !band.inflate(0.5).contains(r.bottomRight)) {
            problems.add('$n cut by the band $r');
          }
          if (!t.hitTestOnBinding(r.center).path.any((h) => identical(h.target, ro) || (h.target is RenderObject && _under(h.target as RenderObject, ro)))) {
            problems.add('$n covered at ${r.center}');
          }
          boxes.add((n, r));
        }
        for (var i = 0; i < boxes.length; i++) {
          for (var j = i + 1; j < boxes.length; j++) {
            final x = boxes[i].$2.intersect(boxes[j].$2);
            final a = boxes[i].$2, b = boxes[j].$2;
            final nested = (a.contains(b.topLeft) && a.contains(b.bottomRight - const Offset(0.1, 0.1))) || (b.contains(a.topLeft) && b.contains(a.bottomRight - const Offset(0.1, 0.1)));
            if (x.width > 0.5 && x.height > 0.5 && !nested) {
              problems.add('${boxes[i].$1} overlaps ${boxes[j].$1}');
            }
          }
        }
        expect(problems, isEmpty);
        await settle(t);
      });

      testWidgets('$skin, $tab tab: Tab reaches every band control that takes a click (13 S56a)', (t) async {
        await start(t);
        await signIn(t, 'secret');
        await openTab(t, tab);
        if (tab == 'Players' || tab == 'Bans') {
          await pickRow(t, 0, tab == 'Players' ? 'Ben' : '192.0.2.99');
        }
        bool mine(Element e) {
          var hit = false;
          e.visitAncestorElements((a) {
            hit = a.widget is RconBand;
            return !hit;
          });
          return hit;
        }

        final all = <String>{
          for (final e in find.byWidgetPredicate((w) => (w is Interactive && w.onTap != null) || (w is KeyTap && w.onTap != null)).evaluate())
            if (mine(e)) nameOf(e),
        };
        expect(all, isNotEmpty);
        await t.tap(key('rcon:password'));
        await t.pump();
        final reached = <String>{};
        for (var i = 0; i < 400 && !all.every(reached.contains); i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pump();
          final e = keyTarget(FocusManager.instance.primaryFocus);
          if (e != null && e.mounted && mine(e)) {
            reached.add(nameOf(e));
          }
        }
        expect(<String>[for (final n in all) if (!reached.contains(n)) n], isEmpty);
        await settle(t);
      });
    }
  }
}

bool _under(RenderObject hit, RenderObject target) {
  RenderObject? p = hit;
  while (p != null) {
    if (identical(p, target)) {
      return true;
    }
    p = p.parent;
  }
  return false;
}
