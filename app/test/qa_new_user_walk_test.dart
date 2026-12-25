// First-run walkthrough: the first five minutes of a new user, in every skin and at the smallest and the default
// window size. A fresh profile (no test settings), no first start question (13 S70a), a game, its list, a server, its details,
// Connect without the game installed. Fails on any exception, overflow or missing text.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show SkinButton;
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ServerRecord;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'qa_fonts.dart';
import 'support.dart';

const q3 = 'Quake 3 Arena';

FakeNet _net() {
  final rows = <ServerRecord>[
    rec('Frag Fest #1', '198.51.100.1', 27960, players: 3, ping: 5),
    rec('${'Very long server name with colours ^1red ^2green and more text ' * 3}end', '198.51.100.2', 27960, players: 15, max: 16),
    rec('\u65e5\u672c\u8a9e\u30b5\u30fc\u30d0\u30fc', '198.51.100.3', 27961, players: 0, map: 'q3dm17'),
    rec('Locked', '198.51.100.4', 27960, password: true),
    for (var i = 0; i < 40; i++) rec('Server $i', '198.51.101.${i + 1}', 27960, players: i % 9, ping: 20 + i),
  ];
  return FakeNet(
    internet: {q3: [for (final r in rows) r]},
    answers: {for (final r in rows) '${r.host}:${r.port}': r},
  );
}

void main() {
  setUpAll(loadRealFonts);
  for (final skin in const ['reHLSW', 'reHLSW Retro', '2003']) {
    for (final size in const [Size(1000, 600), Size(1480, 940)]) {
      testWidgets('new user walk: $skin at ${size.width.toInt()} x ${size.height.toInt()}', (t) async {
        GameIcon.dir = '../assets/icons/games';
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        // a fresh profile: no keys at all, the program's own defaults
        final settings = plat.Settings();
        final ui = UiSettings(settings);
        if (skin != 'reHLSW') {
          ui.setSkin(skin);
        }
        final m = ServersModel(catalog: catalog, net: _net(), settings: settings, fs: plat.MemFs(), userDir: '/user');
        final launcher = FakeLauncher();
        final errors = <String>[];
        void step(String what) {
          final e = t.takeException();
          if (e != null) {
            errors.add('$what: ${e is FlutterError ? e.toStringDeep().split(String.fromCharCode(10)).where((l) => l.contains('overflowed') || l.contains('file:///')).take(4).join(' | ') : e}');
          }
        }

        await t.pumpWidget(
          RehlswApp(ui: ui, model: m, launcher: launcher, store: MemStore(), system: FakeSystem(), startNotices: true),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        step('first frame');

        // 1. the first start asks nothing (13 S70a)
        expect(find.byKey(const ValueKey<String>('welcome:card')), findsNothing, reason: 'no welcome overlay');
        expect(find.byKey(const ValueKey<String>('join-dialog:Usage statistics')), findsNothing, reason: 'no usage statistics question');
        step('no question');

        // 2. no game yet: a hint that names a place the user can see (05 L24)
        expect(m.game, isEmpty);
        final hint = find.textContaining('Choose a game');
        expect(hint, findsOneWidget, reason: 'the empty Internet list says what to do');
        final said = (t.widget(hint) as Text).data ?? '';
        if (said.contains('filter below') || said.contains('Game box above')) {
          expect(find.byKey(const ValueKey<String>('filter:game')), findsOneWidget, reason: '"$said" but the filter has no game box');
          // 05 L14e: no game chosen reads "All games" in the box, as the old app, never the first game of the list
          final box = t.widget<ChoiceBox>(find.byKey(const ValueKey<String>('filter:game')));
          expect(box.value, 'All games');
          expect(box.choices.first, 'All games');
        } else {
          expect(said, contains('sidebar'));
          expect(find.byKey(const ValueKey<String>('servers-sidebar')), findsOneWidget, reason: '"$said" but no sidebar is shown');
        }
        step('empty list');

        // 3. a game: its list
        m.chooseGame(q3);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(m.view, isNotEmpty);
        expect(find.descendant(of: find.byType(ServerList), matching: find.text('Frag Fest #1')), findsOneWidget);
        step('list');

        // 4. a server, its details
        await t.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Frag Fest #1')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(m.selected?.rec.name, 'Frag Fest #1');
        step('select');
        ui.setInfo(true);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        step('details');

        // 5. Connect without the game installed: Game required, nothing starts (07 J13)
        final connect = find.byKey(const ValueKey<String>('button:connect'));
        if (connect.evaluate().isNotEmpty) {
          await t.tap(connect.first, warnIfMissed: false);
        } else {
          await t.tap(find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Connect').last, warnIfMissed: false);
        }
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(launcher.started, isEmpty);
        final dialog = find.byKey(const ValueKey<String>('join-dialog:Game required'));
        expect(dialog, findsOneWidget, reason: 'Connect says the game is needed');
        step('connect');
        // every button of the dialog is whole inside it (no button cut off by the dialog edge)
        final box = t.getRect(dialog);
        final buttons = find.descendant(of: dialog, matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('join-button:')));
        expect(buttons, findsWidgets);
        for (final b in buttons.evaluate()) {
          final r = t.getRect(find.byWidget(b.widget));
          if (r.left < box.left - 0.5 || r.right > box.right + 0.5) {
            errors.add('connect: ${(b.widget.key! as ValueKey<String>).value} at ${r.left.round()}..${r.right.round()} outside the dialog ${box.left.round()}..${box.right.round()}');
          }
        }

        // 6. every other tab once
        for (final tab in ServersTab.values) {
          m.setTab(tab);
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          step('tab ${tab.label}');
        }
        expect(errors, isEmpty, reason: errors.join('\n'));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      });
    }
  }

  testWidgets('sidebar hidden: the hint says how to reach the game choice (05 L24b)', (t) async {
    final settings = plat.Settings()..setBool('srv.sidebar', false);
    final m = ServersModel(catalog: catalog, net: _net(), settings: settings, fs: plat.MemFs(), userDir: '/user');
    await pumpApp(t, m, ui: UiSettings(settings));
    expect(find.byKey(const ValueKey<String>('servers-sidebar')), findsNothing);
    expect(find.text('Show the sidebar and choose a game to list its internet servers.'), findsOneWidget);
  });
}
