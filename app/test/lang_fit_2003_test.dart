// 13 S65h: in 2003 Original no button of the Settings page or the Games window is narrower than its translated label,
// in every shipped language; a wider Settings window widens both columns.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show AppJoinUi;
import 'package:rehlsw/ui/settings/settings_2003.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show JoinEntry, LibraryEntry;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_test.dart' show entries;
import 'library_test.dart' show library;
import 'qa_fonts.dart';
import 'support.dart';

Future<UiSettings> pumpSettings2003(WidgetTester t, Size size) async {
  final ui = UiSettings.memory()..setSkin('2003');
  final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
  addTearDown(ctl.dispose);
  await t.binding.setSurfaceSize(Size(size.width + 40, size.height + 40));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Skin(
        ui: ui,
        child: Overlay(
          initialEntries: <OverlayEntry>[
            OverlayEntry(
              builder: (_) => Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await t.pump();
  return ui;
}

Future<void> pumpGames2003(WidgetTester t, double width) async {
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = Size(width, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final lib = library(
    entries: <LibraryEntry>[
      ...entries(),
      LibraryEntry(id: 'hl-won-1')
        ..title = 'Half-Life (WON 1.1.1.0)'
        ..gameKey = 'halflife_won'
        ..exePath = r'C:\Games\Half-Life\hl.exe'
        ..path = r'C:\Games\Half-Life'
        ..goldVersion = '1.1.1.0',
    ],
  );
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: classicSkinThemes['2003 Original']!,
        child: Overlay(
          initialEntries: <OverlayEntry>[
            OverlayEntry(
              builder: (_) => GamesWindow(
                library: lib,
                ui: UiSettings.memory(),
                iconOf: (k, [mod = '', entry = '']) => k,
                actions: gamesActions(lib, FakeLauncher(), findServers: (_) {}),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await t.pump();
  await t.tapAt(t.getCenter(find.byKey(const ValueKey<String>('game-icon:hl-won-1'))));
  await t.pump();
}

/// Buttons narrower than their label needs (a label starts at least 6 px in), and buttons that end right of [edge].
List<String> cutButtons(WidgetTester t, double edge) => <String>[
  for (final e in find.byType(PxButton).evaluate())
    if (e.widget case final PxButton b)
      if (e.renderObject case final RenderBox r when r.hasSize) ...<String>[
        if (r.size.width + 0.5 < Px.measure(b.label) + 12) '"${tr(b.label)}" is ${r.size.width.round()}, needs ${(Px.measure(b.label) + 12).round()}',
        if (r.localToGlobal(Offset.zero).dx + r.size.width > edge + 0.5) '"${tr(b.label)}" ends past $edge',
      ],
];

/// Pairs of buttons drawn over each other.
List<String> overlappingButtons(WidgetTester t) {
  final boxes = <(String, Rect)>[
    for (final e in find.byType(PxButton).evaluate())
      if (e.renderObject case final RenderBox r when r.hasSize) (tr((e.widget as PxButton).label), r.localToGlobal(Offset.zero) & r.size),
  ];
  return <String>[
    for (var i = 0; i < boxes.length; i++)
      for (var j = i + 1; j < boxes.length; j++)
        if (boxes[i].$2.intersect(boxes[j].$2) case final Rect x when x.width > 0.5 && x.height > 0.5) '"${boxes[i].$1}" over "${boxes[j].$1}"',
  ];
}

void main() {
  setUpAll(loadRealFonts);
  final langs = Lang.files(const plat.IoFs(), '../data', Directory.systemTemp.createTempSync('rehlsw-lang-fit-2003').path);

  testWidgets('13 S65h: English keeps the old places of the 2003 Settings page', (t) async {
    await pumpSettings2003(t, SettingsWindow.size2003);
    Rect at(String key) => t.getRect(find.byKey(ValueKey<String>(key)));
    final page = t.getRect(find.byKey(const ValueKey<String>('settings-window'))).topLeft;
    expect(SettingsInterface2003.columnWidth(SettingsWindow.size2003.width - 9), 255);
    expect(SettingsWindow.visibleSizeFor(UiSettings.memory()..setSkin('2003')).width, 560);
    expect(at('settings:lang-folder').shift(-page), const Rect.fromLTWH(21, 258, 124, 24));
    expect(at('settings:lang-template').shift(-page), const Rect.fromLTWH(153, 258, 123, 24));
    expect(at('settings:check-updates').shift(-page), const Rect.fromLTWH(21, 442, 124, 24));
    expect(at('settings:credits').shift(-page), const Rect.fromLTWH(153, 442, 123, 24));
    expect(at('settings:theme-customize').shift(-page), const Rect.fromLTWH(284, 153, 125, 24));
    expect(at('settings:theme-import').shift(-page), const Rect.fromLTWH(415, 153, 124, 24));
    expect(at('settings:skin').shift(-page).left, 331);
    expect(at('settings:skin').width, 208);
    expect(at('settings:density').shift(-page), isA<Rect>().having((r) => (r.left, r.width), 'place', (331.0, 208.0)));
  });

  testWidgets('13 S65h: a wider 2003 Settings window widens both columns alike', (t) async {
    await pumpSettings2003(t, const Size(1000, 600));
    final page = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
    final custom = t.getRect(find.byKey(const ValueKey<String>('settings:theme-customize')));
    final imp = t.getRect(find.byKey(const ValueKey<String>('settings:theme-import')));
    final folder = t.getRect(find.byKey(const ValueKey<String>('settings:lang-folder')));
    final template = t.getRect(find.byKey(const ValueKey<String>('settings:lang-template')));
    expect(imp.right - custom.left, 475);
    expect(template.right - folder.left, 475);
    expect(custom.left - template.right, 8);
    expect(page.right - imp.right, 21);
    expect(cutButtons(t, page.right - 9), isEmpty);
    expect(overlappingButtons(t), isEmpty);
  });

  const fastLangs = <String>{'German', 'Russian', 'Greek', 'Portuguese'};
  for (final l in langs.available().where((l) => l.key != 'English')) {
    final localeTags = fastLangs.contains(l.key) ? null : const <String>['slow'];
    testWidgets('13 S65h ${l.key}: no button of the 2003 Settings page is narrower than its label', tags: localeTags, (t) async {
      Lang.load(langs, l.key);
      addTearDown(() => Lang.use('English', const {}));
      // the size the window asks the runner for in this language (13 S19g)
      final want = SettingsWindow.visibleSizeFor(UiSettings.memory()..setSkin('2003'));
      expect(want.width, greaterThanOrEqualTo(SettingsWindow.size2003.width));
      await pumpSettings2003(t, Size(want.width, SettingsWindow.size2003.height));
      final page = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
      expect(cutButtons(t, page.right - 9), isEmpty);
      expect(overlappingButtons(t), isEmpty);
      for (final e in find.byType(PxCheck).evaluate()) {
        final r = e.renderObject! as RenderBox;
        expect(r.localToGlobal(Offset.zero).dx + r.size.width, lessThanOrEqualTo(page.right - 9), reason: tr((e.widget as PxCheck).label));
      }
      // the boxes of the right column start after its longest label
      final label = Px.measure('Skin') > Px.measure('Theme') ? 'Skin' : 'Theme';
      expect(t.getRect(find.byKey(const ValueKey<String>('settings:skin'))).left - page.left, greaterThanOrEqualTo(page.width / 2 + 4 + Px.measure(label)));
    });

    testWidgets('13 S65h ${l.key}: the narrow 2003 Games window keeps its button uncut and wraps its title', tags: localeTags, (t) async {
      Lang.load(langs, l.key);
      addTearDown(() => Lang.use('English', const {}));
      const width = 245.0;
      await pumpGames2003(t, width);
      expect(cutButtons(t, width - 6), isEmpty);
      expect(overlappingButtons(t), isEmpty);
      final add = t.getRect(find.byKey(const ValueKey<String>('games:add')));
      expect(find.byKey(const ValueKey<String>('games:mods')), findsNothing);
      final list = t.getRect(find.byKey(const ValueKey<String>('games-list')));
      expect(list.bottom, lessThanOrEqualTo(add.top - 2));
      // the list is the window less 12 and its 17 px scroll bar; the toggle [-] follows the first line
      final toggle = Px.measure('[-]', size: 10);
      final lines = classicTitleLines(tr('AVAILABLE OPEN-SOURCE CLIENTS'), width - 12 - 17, toggle);
      expect(lines.join(' '), tr('AVAILABLE OPEN-SOURCE CLIENTS'));
      expect(Px.measure(lines.first, size: 10, raw: true) + 7 + 6 + toggle, lessThanOrEqualTo(width - 12 - 17), reason: lines.first);
      for (final line in lines.skip(1)) {
        expect(Px.measure(line, size: 10, raw: true) + 14, lessThanOrEqualTo(width - 12 - 17), reason: line);
      }
    });
  }

  testWidgets('13 S65h: the 2003 Games window places its button below the list', (t) async {
    await pumpGames2003(t, 290);
    expect(cutButtons(t, 290 - 6), isEmpty);
    expect(find.byKey(const ValueKey<String>('games:add')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('games:mods')), findsNothing);
    expect(t.getRect(find.byKey(const ValueKey<String>('games-list'))).bottom, 640 - 34);
  });

  testWidgets('2003 Settings: Reset button never overlaps APPEARANCE heading in Russian, Slovak, and all languages', (t) async {
    for (final key in const <String>['English', 'Russian', 'Slovak', 'Greek', 'Bulgarian', 'Portuguese']) {
      Lang.load(langs, key);
      addTearDown(() => Lang.use('English', const {}));
      final ui = UiSettings.memory()..setSkin('2003');
      ui.setColourValues(ui.colourValues.copyWith(brightness: 0.4));
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      final want = SettingsWindow.visibleSizeFor(ui);
      await t.binding.setSurfaceSize(Size(want.width + 40, SettingsWindow.size2003.height + 40));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: want.width,
                      height: SettingsWindow.size2003.height,
                      child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      final page = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
      final resetRect = t.getRect(find.byKey(const ValueKey<String>('settings:colour-reset')));
      final col = SettingsInterface2003.columnWidth(want.width - 9);
      final rx = page.left + 21 + col + 8;
      final headingRight = rx + Px.measure('APPEARANCE');
      expect(headingRight + 8, lessThanOrEqualTo(resetRect.left + 0.5), reason: key);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('2003 Server info: dynamic left labels never clip past x=0 or overlap Players field in Greek, Bulgarian, Portuguese', (t) async {
    // English preserves exact classic 2003 geometry.
    Lang.use('English', const {});
    expect(InfoBody2003.fieldLabelRight(), 84.0);
    expect(InfoBody2003.detailLabelWidth(), 90.0);
    expect(InfoBody2003.windowWidth(), 468.0);

    for (final key in const <String>['English', 'Greek', 'Bulgarian', 'Portuguese', 'Russian', 'German']) {
      Lang.load(langs, key);
      addTearDown(() => Lang.use('English', const {}));
      final fieldR = InfoBody2003.fieldLabelRight();
      for (final l in const <String>['Server:', 'Game:', 'IP Address:', 'Map:', 'Players:']) {
        expect(fieldR - Px.measure(l), greaterThanOrEqualTo(12.0), reason: '$key $l');
      }
      final detW = InfoBody2003.detailLabelWidth();
      for (final k in const <String>['Limits', 'Friendly Fire', 'Version', 'Clients', 'AddOns', 'Anticheat Tool', 'Ranking']) {
        final lbl = infoDetailLabel(k);
        expect(12.0 + detW - Px.measure(lbl, size: 11, raw: true), greaterThanOrEqualTo(12.0), reason: '$key $k');
      }
      // Check both widened windowWidth and fixed 468 px width for non-overlapping Players / Latency row.
      for (final w in <double>[468.0, InfoBody2003.windowWidth()]) {
        await t.binding.setSurfaceSize(Size(w + 20, 600));
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RehlswTheme(
              colors: classicSkinThemes['2003 Original']!,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: w,
                  height: 543,
                  child: InfoBody2003(
                    width: w,
                    height: 543,
                    titleBar: 31,
                    name: 'Test Server',
                    game: 'Quake 3 Arena',
                    address: '198.51.100.3:27960',
                    map: 'q3dm6',
                    players: '5 / 16',
                    latency: '45',
                    locked: false,
                    pings: const <int>[45],
                    lines: const <(String, String)>[
                      ('Limits', '15 min'),
                      ('Friendly Fire', 'No'),
                      ('Version', '1.32c'),
                      ('AddOns', 'None'),
                      ('Anticheat Tool', 'None'),
                    ],
                    playerRows: const <(String, String, String)>[],
                    playersHint: '',
                    cvarsOpen: false,
                    cvars: const <List<String>>[],
                    cvarsHint: '',
                    autoRetry: false,
                    onAutoRetry: (_) {},
                    onCvars: () {},
                    onJoin: () {},
                    onRefresh: () {},
                    onClose: () {},
                    nameRuns: (raw, {keepWhite = false}) => <(String, String?)>[(raw, null)],
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        final playersRect = t.getRect(find.byKey(const ValueKey<String>('info-field:Players')));
        final latRect = t.getRect(find.byKey(const ValueKey<String>('info-field:Latency')));
        final latLabelLeft = latRect.left - 4 - Px.measure('Latency:');
        expect(playersRect.right, lessThanOrEqualTo(latLabelLeft), reason: '$key at width $w');
        await t.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('2003 Original: live language switch updates PxCanvas sig on Tab2003, PxButton, PxCheck, and oldHeaderCell', (t) async {
    addTearDown(() => Lang.use('English', const <String, String>{}));
    Lang.use('English', const <String, String>{});

    late BuildContext hostCtx;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: classicSkinThemes['2003 Original']!,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (ctx) {
                  hostCtx = ctx;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Tab2003(key: const ValueKey<String>('t2003'), label: 'General', selected: true, onTap: () {}),
                      PxButton('Close', key: const ValueKey<String>('b2003'), width: 90, onTap: () {}),
                      PxCheck('Remember', key: const ValueKey<String>('c2003'), checked: true, onChanged: (_) {}),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();

    // Also open the 2003 Choose dialog so oldHeaderCell is mounted.
    final chooseFuture = AppJoinUi(() => hostCtx, iconOf: (_) => 'quake3').choose(
      'Quake 3 Arena',
      <JoinEntry?>[
        const JoinEntry(id: 'e1', title: 'Quake 3', exe: r'C:\q3\quake3.exe'),
      ],
    );
    await t.pump();

    Object? sigOf(String key) => t.widget<PxCanvas>(
      find.descendant(of: find.byKey(ValueKey<String>(key)), matching: find.byType(PxCanvas)).first,
    ).sig;

    final beforeTab = sigOf('t2003');
    final beforeBtn = sigOf('b2003');
    final beforeChk = sigOf('c2003');
    final beforeHdr = sigOf('choose-col:game');

    // Use same-length translations to confirm sig changes via Lang.changes.value even when width is unchanged.
    Lang.use('TestLang', const <String, String>{
      'General': 'Général',
      'Close': 'Clore',
      'Remember': 'Memorise',
      'Game': 'Jeux',
    });
    await t.pump();

    expect(sigOf('t2003'), isNot(equals(beforeTab)));
    expect(sigOf('b2003'), isNot(equals(beforeBtn)));
    expect(sigOf('c2003'), isNot(equals(beforeChk)));
    expect(sigOf('choose-col:game'), isNot(equals(beforeHdr)));

    await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
    await t.pump();
    await chooseFuture;
  });
}
