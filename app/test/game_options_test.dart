// 08 G23, G23a: the Game Options window on a long-time user's library: the title and notes from the
// core, the mod check boxes, the family's parameters switching the launch options, OK writes, Cancel does not.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/widgets/menus.dart' show HoverTip;
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<AppLibrary> open(
  WidgetTester t,
  String title, {
  RehlswColors? colors,
  Future<String?> Function(String)? pickImage,
  String? iconDir,
  Map<String, String>? settings,
  VoidCallback? onSettingsChanged,
}) async {
  var shown = false;
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(1200, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final lib = library(entries: ownerEntries());
  final e = lib.lib.entries.firstWhere((x) => x.title == title);
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: colors ?? RehlswColors.dark,
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (context) => Builder(
                builder: (context) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!shown) {
                      shown = true;
                      showGameOptions(
                        context,
                        lib,
                        e,
                        iconOf: (k, [mod = '', entry = '']) => k,
                        pickImage: pickImage,
                        iconDir: iconDir,
                        settings: settings,
                        onSettingsChanged: onSettingsChanged,
                      );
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
  return lib;
}

class _Desk extends StubDesktopPlatform {
  String? opened;
  @override
  void openFolder(String path) => opened = path;
}

void main() {
  testWidgets('G23: Add a version... beside the Half-Life version opens usergames', (t) async {
    var calls = 0;
    GameOptionsBody.openUserGames = () => calls++;
    addTearDown(() => GameOptionsBody.openUserGames = null);
    await open(t, 'Half-Life (WON)');
    await t.ensureVisible(key('options:add-version'));
    await t.tap(key('options:add-version'));
    await t.pump();
    expect(calls, 1);
    final dir = Directory.systemTemp.createTempSync('rehlsw-ug');
    addTearDown(() => dir.deleteSync(recursive: true));
    final desk = _Desk();
    final ug = openUserGamesFolder(dir.path, desktop: desk);
    expect(desk.opened, ug);
    expect(Directory(ug).existsSync(), isTrue);
    expect(ug.endsWith('usergames'), isTrue);
  });

  testWidgets('13 S52d two Game Options at once (two games) share no parts', (t) async {
    final lib = await open(t, 'Arma 3');
    final ctx = t.element(find.byType(SizedBox).first);
    showGameOptions(ctx, lib, lib.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)'), iconOf: (k, [mod = '', entry = '']) => k);
    await t.pump();
    await t.pump();
    expect(t.takeException(), isNull, reason: 'one key for both windows');
    expect(find.text('Options - Arma 3'), findsOneWidget);
    expect(find.textContaining('Options - Half-Life'), findsOneWidget);
  });

  testWidgets('the Half-Life version row is for the Half-Life engine only, not for every A2S game', (t) async {
    await open(t, 'Arma 3');
    expect(find.text('Options - Arma 3'), findsOneWidget);
    expect(find.text('Half-Life version:'), findsNothing);
  });

  testWidgets('launcher game: When joining a server reads and updates join.mode.<key>', (t) async {
    final settings = <String, String>{'join.mode.arma3': 'direct'};
    var saved = 0;
    await open(t, 'Arma 3', settings: settings, onSettingsChanged: () => saved++);
    expect(find.text('When joining a server:'), findsOneWidget);
    expect(find.text('Start the game directly'), findsOneWidget);
    await t.ensureVisible(key('options:join-mode'));
    await t.tap(key('options:join-mode'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ask each time'));
    await t.pumpAndSettle();
    await t.ensureVisible(key('options:ok'));
    await t.tap(key('options:ok'));
    await t.pump();
    expect(settings.containsKey('join.mode.arma3'), isFalse);
    expect(saved, 1);
  });

  testWidgets('base game with mods: title, preset note, all mods with their names, both check boxes, the parameters (08 G23a)', (t) async {
    final lib = await open(t, 'Half-Life (WON)');
    expect(find.text('Options - Half-Life'), findsOneWidget);
    expect(find.text('Used to join Half-Life (WON) servers.'), findsOneWidget);
    expect(find.text('Change executable for all mods (3)'), findsOneWidget);
    expect(find.text('Counter-Strike, Day of Defeat, Team Fortress Classic'), findsOneWidget);
    expect(key('options:show-version'), findsOneWidget);
    expect(find.text('List mods as individual games'), findsOneWidget);
    expect(find.text('Half-Life version:'), findsOneWidget);
    expect(find.text('GAME CONFIG (JOINING SERVERS)'), findsWidgets);
    expect(key('options:param:Enable console'), findsOneWidget);
    expect(find.textContaining('+rcon_password'), findsNothing);
    // a parameter switches the launch options; OK writes them, the window closes
    await t.ensureVisible(key('options:param:Enable console'));
    await t.tap(key('options:param:Enable console'));
    await t.pump();
    expect(t.widget<EditableText>(find.descendant(of: key('options:launch'), matching: find.byType(EditableText))).controller.text, '-console');
    await t.ensureVisible(key('options:ok'));
    await t.tap(key('options:ok'));
    await t.pump();
    expect(key('game-options'), findsNothing);
    expect(lib.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)').launchOptions, '-console');
  });

  testWidgets('a mod: Show version in name and List as individual game; Cancel leaves the entry as it was', (t) async {
    final lib = await open(t, 'Counter-Strike (WON 1.1.1.0)');
    expect(find.text('Options - Counter-Strike'), findsOneWidget);
    expect(key('options:show-version'), findsOneWidget);
    expect(find.text('List as individual game'), findsOneWidget);
    expect(key('options:all-mods'), findsNothing);
    await t.ensureVisible(key('options:listed'));
    await t.tap(key('options:listed'));
    await t.pump();
    await t.ensureVisible(key('options:cancel'));
    await t.tap(key('options:cancel'));
    await t.pump();
    final e = lib.lib.entries.firstWhere((x) => x.title == 'Counter-Strike (WON 1.1.1.0)');
    expect(e.listed, isNull);
    expect(e.launchOptions, '-game cstrike');
  });

  testWidgets('a mod: ticking Show version in name displays its WON version in the Games list', (t) async {
    final lib = await open(t, 'Counter-Strike (WON 1.1.1.0)');
    await t.ensureVisible(key('options:show-version'));
    await t.tap(key('options:show-version'));
    await t.pump();
    await t.ensureVisible(key('options:ok'));
    await t.tap(key('options:ok'));
    await t.pump();
    final row = lib.lib.listRows().firstWhere((r) => r.entry.title == 'Counter-Strike (WON 1.1.1.0)');
    expect(row.note, 'WON 1.1.1.0');
  });

  Future<(AppLibrary, String, Directory)> pickTwice(WidgetTester t) async {
    final d = Directory.systemTemp.createTempSync('opticon');
    addTearDown(() => d.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    final png = File('${d.path}${sep}pick.png')
      ..writeAsBytesSync(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=='));
    final bad = File('${d.path}${sep}fake.png')..writeAsStringSync('not a picture');
    var src = bad.path;
    final icons = '${d.path}${sep}icons';
    final lib = await open(t, 'Quake 3 Arena', pickImage: (_) async => src, iconDir: icons);
    // the picture is read and decoded off the test clock: wait for its result, not for a fixed time (a busy computer is slow)
    Future<void> change(Finder done) async {
      await t.runAsync(() async => t.tap(key('options:icon-change')));
      for (var i = 0; i < 400 && done.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await t.pump();
      }
    }

    await t.ensureVisible(key('options:icon-change'));
    await change(find.text('This file is not a .png picture.'));
    expect(find.text('This file is not a .png picture.'), findsOneWidget);
    expect(key('options:icon-file'), findsNothing);
    src = png.path;
    await change(key('options:icon-file'));
    expect(key('options:icon-file'), findsOneWidget);
    // nothing written before OK
    expect(Directory(icons).existsSync(), isFalse);
    return (lib, icons, d);
  }

  testWidgets('Change icon...: a wrong file gets a note; the picked picture is shown, scaled to 32 and 16 px, written by OK', (t) async {
    final (lib, icons, _) = await pickTwice(t);
    final sep = Platform.pathSeparator;
    final e = lib.lib.entries.firstWhere((x) => x.title == 'Quake 3 Arena');
    expect(e.iconFile, '');
    await t.ensureVisible(key('options:ok'));
    await t.tap(key('options:ok'));
    await t.pump();
    final base = '$icons$sep${e.id.toLowerCase()}';
    expect(e.iconFile, '$base-32.png');
    expect(File('$base-32.png').existsSync(), isTrue);
    expect(File('$base-16.png').existsSync(), isTrue);
  });

  testWidgets('Change icon... then Cancel: nothing written, the entry keeps its icon', (t) async {
    final (lib, icons, _) = await pickTwice(t);
    await t.ensureVisible(key('options:cancel'));
    await t.tap(key('options:cancel'));
    await t.pump();
    expect(Directory(icons).existsSync(), isFalse);
    expect(lib.lib.entries.firstWhere((x) => x.title == 'Quake 3 Arena').iconFile, '');
  });

  test('the texts of the window come from the core', () {
    final lib = library(entries: ownerEntries());
    final e = lib.lib.entries.firstWhere((x) => x.title == 'Quake 3 Arena');
    final o = GameOptions(lib.catalog, lib.fs, e);
    // CJ17: the example is the join itself (template, mod, password form)
    expect(o.launchExample(JoinTemplates(lib.catalog)), 'Example: +set fs_game <MOD> +set password <PASSWORD> +connect 192.168.1.10:27015');
  });

  for (final (label, colors) in <(String, RehlswColors)>[
    ('Modern', RehlswColors.dark),
    ('Retro', RehlswColors.bright),
  ]) {
    testWidgets('$label: Game preset ChoiceBox switches Half-Life version, params, example live and persists on OK / rolls back on Cancel', (t) async {
      final lib = await open(t, 'Half-Life (WON)', colors: colors);
      final presetFinder = key('options:preset');
      expect(presetFinder, findsOneWidget);
      final choice = t.widget<ChoiceBox>(presetFinder);
      expect(choice.value, 'halflife_won');
      expect(choice.choices.first, '');
      expect(find.text('Half-Life version:'), findsOneWidget);
      expect(key('options:param:Enable console'), findsOneWidget);

      // Switch to Quake 3 Arena: Half-Life version disappears, params & example update live.
      choice.onChanged('quake3');
      await t.pump();
      expect(find.text('Half-Life version:'), findsNothing);
      expect(find.text('Used to join Quake 3 Arena servers.'), findsOneWidget);
      expect(key('options:param:Allow custom pk3 files'), findsOneWidget);
      expect(find.textContaining('+set fs_game <MOD>'), findsOneWidget);

      // Cancel rolls back without changing the entry.
      await t.ensureVisible(key('options:cancel'));
      await t.tap(key('options:cancel'));
      await t.pump();
      expect(lib.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)').gameKey, 'halflife_won');

      // Reopen, switch to Quake 3 Arena, and click OK: persists gameKey and clears buildVersion.
      await t.pumpWidget(const SizedBox());
      final lib2 = await open(t, 'Half-Life (WON)', colors: colors);
      final entry = lib2.lib.entries.firstWhere((x) => x.title == 'Half-Life (WON)')..buildVersion = '1.1.1.0';
      t.widget<ChoiceBox>(key('options:preset')).onChanged('quake3');
      await t.pump();
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await t.pump();
      expect(entry.gameKey, 'quake3');
      expect(entry.buildVersion, anyOf(isNull, isEmpty));
    });
  }

  testWidgets('parameter checkboxes expose HoverTip with description and CLI flag', (t) async {
    await open(t, 'Half-Life (WON)');
    final paramFinder = key('options:param:Enable console');
    expect(paramFinder, findsOneWidget);
    final tipFinder = find.ancestor(of: paramFinder, matching: find.byType(HoverTip));
    expect(tipFinder, findsOneWidget);
    final tip = t.widget<HoverTip>(tipFinder);
    expect(tip.message(), 'Enables the developer console (-console)');

    // Hovering for 500 ms shows the tooltip text in the overlay.
    await t.ensureVisible(paramFinder);
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    addTearDown(g.removePointer);
    await g.moveTo(t.getCenter(paramFinder));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Enables the developer console (-console)'), findsOneWidget);
  });
}
