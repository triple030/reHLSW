// 08 G23b: Game Options in the Original looks is the old window: as tall as its content, the old gaps and colours,
// every control acts.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/widgets/controls.dart' show ComboBox, Label;
import 'package:rehlsw/ui/widgets/menus.dart' show HoverTip;
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show LibraryEntry;

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;
import 'skins_support.dart' show faces;

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<AppLibrary> open(WidgetTester t, String look, String title, {List<LibraryEntry> extra = const <LibraryEntry>[]}) async {
  var shown = false;
  await faces(t);
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(1200, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final lib = library(entries: [...ownerEntries(), ...extra]);
  final e = lib.lib.entries.firstWhere((x) => x.title == title);
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: classicSkinThemes['$look Original']!,
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (context) => Builder(
                builder: (context) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!shown) {
                      shown = true;
                      showGameOptions(context, lib, e, iconOf: (k, [mod = '', entry = '']) => k);
                    }
                  });
                  return const SizedBox();
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump();
  await t.pump();
  return lib;
}

/// The colour of the label [text] in any build (old pixel text or a reHLSW label).
Color? colorOf(WidgetTester t, String text) {
  for (final e in find.byWidgetPredicate((w) => (w is OldText && w.text == text) || (w is Label && w.text == text)).evaluate()) {
    final w = e.widget;
    return w is OldText ? w.color : (w as Label).color;
  }
  return null;
}

void main() {
  for (final look in const <String>['2003']) {
    for (final title in const <String>['Quake 3 Arena', 'Half-Life (WON)', 'Counter-Strike (WON 1.1.1.0)', 'Arma 3']) {
      testWidgets('$look Original, $title: the old window as tall as its content, every row in view, the old places (G23b)', (t) async {
        await open(t, look, title);
        final win = t.getRect(key('game-options'));
        expect(win.width, 540);
        // nothing scrolls: every row stands in the window (the reHLSW body was shorter than its content)
        for (final s in t.stateList<ScrollableState>(find.descendant(of: key('game-options'), matching: find.byType(Scrollable)))) {
          if (s.position.axis == Axis.vertical && find.ancestor(of: find.byWidget(s.widget), matching: find.byType(EditableText)).evaluate().isEmpty) {
            expect(s.position.maxScrollExtent, 0, reason: 'a part of the window scrolls');
          }
        }
        final top = look == '2005' ? 50.0 : 40.0;
        expect(t.getRect(key('options:preset')).top - win.top, top);
        expect(t.getRect(key('options:preset')).height, 22);
        expect(t.widget(key('options:preset')), isA<ChoiceBox>());
        // the program field 4 px under the section title of 14 px, 16 under the preset note
        expect(t.getRect(key('options:exe')).top - win.top, top + 22 + 18 + 30 + 4 + 1);
        // OK and Cancel 16 (2005 18) above the bottom: the window ends with its content
        final ok = t.getRect(key('options:ok'));
        expect(win.bottom - ok.bottom, look == '2005' ? 18 : 16);
        expect(win.right - t.getRect(key('options:cancel')).right, 20);
        // labels in the text colour, headings gold
        final k = OldInk.of(t.element(key('game-options')), look);
        expect(colorOf(t, 'Start game with:'), k.base);
        expect(colorOf(t, 'LAUNCH OPTIONS'), k.gold);
        expect(find.byType(TitleBar), findsOneWidget);
        // the title where the old window wrote it: 2005 15 px in (bold), 2007 6
        if (look != '2003') {
          expect(t.getTopLeft(key('title-text')).dx - win.left, look == '2005' ? 15 : 6);
        }
      });
    }

    testWidgets('$look Original: parameters, all mods, OK act in the old window (G23b)', (t) async {
      final lib = await open(t, look, 'Half-Life (WON)');
      await t.tap(key('options:param:Enable console'));
      await t.pump();
      expect(t.widget<EditableText>(find.descendant(of: key('options:launch'), matching: find.byType(EditableText))).controller.text, '-console');
      await t.tap(key('options:all-mods'));
      await t.pump();
      await t.tap(key('options:ok'));
      await t.pump();
      expect(key('game-options'), findsNothing);
      expect(lib.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)').launchOptions, '-console');
    });

    testWidgets('$look Original: Game preset ChoiceBox switches sections live and parameter hover line updates without changing height', (t) async {
      final lib = await open(t, look, 'Half-Life (WON)');
      final entry = lib.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)');
      final initialHeight = t.getRect(key('game-options')).height;
      expect(initialHeight, oldOptionsHeight(look, lib, entry));

      // Parameter checkbox has HoverTip and hovering it updates the 18 px hover line without changing window height.
      final paramFinder = key('options:param:Enable console');
      final tipFinder = find.ancestor(of: paramFinder, matching: find.byType(HoverTip));
      expect(tipFinder, findsOneWidget);
      expect(t.widget<HoverTip>(tipFinder).message(), 'Enables the developer console (-console)');

      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: Offset.zero);
      addTearDown(g.removePointer);
      await g.moveTo(t.getCenter(paramFinder));
      await t.pump();
      expect(
        find.descendant(
          of: key('options:param-hover'),
          matching: find.byWidgetPredicate((w) => w is OldText && w.text == '-console: Enables the developer console'),
        ),
        findsOneWidget,
      );
      expect(t.getRect(key('game-options')).height, initialHeight);

      // Switching Game preset to Quake 3 Arena dynamically updates Half-Life version, params, and example, and persists on OK.
      t.widget<ChoiceBox>(key('options:preset')).onChanged('quake3');
      await t.pump();
      expect(find.byWidgetPredicate((w) => w is OldText && w.text == 'Half-Life version:'), findsNothing);
      expect(key('options:param:Allow custom pk3 files'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is OldText && w.text.contains('+set fs_game <MOD>')),
        findsOneWidget,
      );
      await t.tap(key('options:ok'));
      await t.pump();
      expect(entry.gameKey, 'quake3');
    });

    testWidgets('$look Original: a mod, List as individual game; Cancel keeps the entry (G23b)', (t) async {
      final lib2 = await open(t, look, 'Counter-Strike (WON 1.1.1.0)');
      final before = lib2.lib.entries.firstWhere((x) => x.title == 'Counter-Strike (WON 1.1.1.0)').listed;
      await t.tap(key('options:listed'));
      await t.pump();
      await t.tap(key('options:cancel'));
      await t.pump();
      expect(key('game-options'), findsNothing);
      expect(lib2.lib.entries.firstWhere((x) => x.title == 'Counter-Strike (WON 1.1.1.0)').listed, before);
    });

    testWidgets('08 G13b $look Original: a Steam find without a program shows Steam, never Game executable', (t) async {
      // an entry as an old profile kept it: no program, Launcher "", UseSteam false
      final ql = LibraryEntry(id: '00000000-0000-0000-0000-0000000000a1')
        ..title = 'Quake Live'
        ..gameKey = 'quakelive'
        ..steamAppId = 282440
        ..launcher = ''
        ..joinLauncher = ''
        ..useSteam = false;
      await open(t, look, 'Quake Live', extra: [ql]);
      for (final k in const <String>['options:start', 'options:join']) {
        expect(t.widget<ComboBox>(key(k)).value, 'Steam', reason: k);
      }
      expect(find.byWidgetPredicate((w) => (w is OldText && w.text.startsWith('Not set')) || (w is Label && w.text.startsWith('Not set'))), findsNothing);
    });

    testWidgets('$look Original: short viewport scrolls fields while keeping TitleBar and OK/Cancel fixed', (t) async {
      await faces(t);
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = const Size(800, 420);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final lib = library(entries: ownerEntries());
      final e = lib.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)');
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classicSkinThemes['$look Original']!,
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: 540,
                      height: 340,
                      child: GameOptionsBody(
                        lib: lib,
                        entry: e,
                        iconOf: (k, [mod = '', entry = '']) => k,
                        onClose: () {},
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      final titleBefore = t.getRect(find.byType(TitleBar));
      final okBefore = t.getRect(key('options:ok'));
      final presetBefore = t.getRect(key('options:preset'));

      await t.drag(find.byType(SingleChildScrollView), const Offset(0, -140));
      await t.pump();

      expect(t.getRect(find.byType(TitleBar)), titleBefore);
      expect(t.getRect(key('options:ok')), okBefore);
      expect(t.getRect(key('options:preset')).top, lessThan(presetBefore.top));
    });
  }
}
