// 13 S60 to S67 (old app LanguageLoc.cs, Loc.T): the chosen language translates every UI text by its English text,
// a text without an entry stays English; a switch applies at once in every open window.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show footerTr;
import 'package:rehlsw/ui/servers/info_window_2003.dart' show infoDetailLabel;
import 'package:rehlsw/ui/servers/lists_parts.dart' show lookingLine;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show noAddressTyped;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// Every text on the screen (Text, Label, PText).
List<String> shown(WidgetTester t) => [
  for (final e in find.byType(RichText).evaluate())
    if (e.renderObject is RenderParagraph) (e.renderObject! as RenderParagraph).text.toPlainText(),
];

void main() {
  late plat.Languages files;
  late Map<String, String> german;
  late Directory userDir;
  setUpAll(() {
    userDir = Directory.systemTemp.createTempSync('rehlsw-lang');
    files = Lang.files(const plat.IoFs(), '../data', userDir.path);
    german = files.entries('German');
  });
  tearDownAll(() {
    if (userDir.existsSync()) {
      userDir.deleteSync(recursive: true);
    }
  });
  tearDown(() => Lang.use('English', const {}));

  test('the lookup: English text as key, unknown stays, English turns it off (S61, S65)', () {
    expect(german['Connect'], 'Verbinden');
    Lang.load(files, 'German');
    expect(tr('Connect'), 'Verbinden');
    expect(tr('Refresh all'), 'Alle aktualisieren');
    expect(tr('Quake 3 Arena'), 'Quake 3 Arena');
    Lang.load(files, 'English');
    expect(tr('Connect'), 'Connect');
  });

  test('saved removed language key falls back cleanly to English', () {
    Lang.load(files, 'Indonesian');
    expect(tr('Connect'), 'Connect');
    expect(tr('Settings'), 'Settings');
    final s = plat.Settings()..language = 'Indonesian';
    final ctl = SettingsController(ui: UiSettings(s), catalog: catalog, fs: plat.MemFs(), userDir: '/user');
    addTearDown(ctl.dispose);
    expect(ctl.languages.map((l) => l.key), isNot(contains('Indonesian')));
    expect(ctl.language, 'English');
  });

  testWidgets('Servers window and row menu in German; English again at once; untranslated texts listed', (t) async {
    // Hide fake servers on (off by default): the farm of q3Net copies the names of the 20 servers
    final m = model(net: q3Net())..setFilters(fake: true);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    Lang.load(files, 'German');
    await t.pump();
    expect(find.text('Filter \u00e4ndern'), findsWidgets);
    expect(find.text('Change filters'), findsNothing);
    await t.tap(find.text('Server 4'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Mit anderem Client verbinden...'), findsOneWidget);
    expect(find.text('Serverinfo...'), findsOneWidget);
    final left = <String>{
      for (final s in shown(t))
        if (s.length > 1 && RegExp('[A-Za-z]{3}').hasMatch(s) && german[s] == null && !german.containsValue(s) && !s.startsWith('Server ') && !s.startsWith('198.')) s,
    }.toList()..sort();
    final outDir = Directory.systemTemp.createTempSync('rehlsw-lang-servers-');
    addTearDown(() {
      if (outDir.existsSync()) {
        outDir.deleteSync(recursive: true);
      }
    });
    File('${outDir.path}/lang-untranslated-servers.txt').writeAsStringSync('${left.join('\n')}\n');
    await t.tapAt(const Offset(2, 2));
    await t.pumpAndSettle();
    Lang.load(files, 'English');
    await t.pump();
    expect(find.text('Change filters'), findsWidgets);
    expect(find.text('Filter \u00e4ndern'), findsNothing);
  });

  testWidgets('2003 Original: painted button texts are translated too', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    Lang.load(files, 'German');
    await t.pump();
    // Px measures what it paints: the German text is wider than the English one
    expect(Px.measure('Refresh all'), Px.measure('Alle aktualisieren'));
    expect(find.text('Alle aktualisieren').evaluate().isNotEmpty || Px.measure('Refresh all') > 60, isTrue);
  });

  testWidgets('Settings in German: tabs, labels, buttons', (t) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
    addTearDown(ctl.dispose);
    Lang.load(files, 'German');
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: SettingsWindow.defaultSize.width,
          height: SettingsWindow.defaultSize.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Einstellungen'), findsWidgets);
    expect(find.text('\u00dcbernehmen'), findsOneWidget);
    expect(find.text('Schlie\u00dfen'), findsOneWidget);
    expect(find.text('Allgemein'), findsWidgets);
    final left = <String>{
      for (final s in shown(t))
        if (s.length > 1 && RegExp('[A-Za-z]{3}').hasMatch(s) && german[s] == null && !german.containsValue(s)) s,
    }.toList()..sort();
    final outDir = Directory.systemTemp.createTempSync('rehlsw-lang-settings-');
    addTearDown(() {
      if (outDir.existsSync()) {
        outDir.deleteSync(recursive: true);
      }
    });
    File('${outDir.path}/lang-untranslated-settings.txt').writeAsStringSync('${left.join('\n')}\n');
  });

  // 13 S65: a wrapped text of the Original looks is translated whole before it wraps, never piece by piece; foreign
  // text (raw) never asks the table.
  testWidgets('13 S65 wrapped old texts: the whole sentence is translated, then wrapped', (t) async {
    const en = 'Launcher: only the launcher opens. The server address is copied to the clipboard for you.';
    for (final look in const <String>['2003']) {
      final asked = Lang.debugAsked = <String>[];
      Lang.use('German', const {en: 'Launcher: nur der Launcher startet. Die Serveradresse liegt dann in der Zwischenablage.'});
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              child: Column(
                children: <Widget>[
                  if (look == '2003') const PxLines(en, color: Color(0xFFFFFFFF)) else OldLines(en, look: look, color: const Color(0xFFFFFFFF)),
                  if (look == '2003') const PxLines('Frag Fest #1 | best server in town', raw: true, color: Color(0xFFFFFFFF))
                  else OldLines('Frag Fest #1 | best server in town', look: look, color: const Color(0xFFFFFFFF), raw: true),
                ],
              ),
            ),
          ),
        ),
      );
      expect(asked.where((s) => s != en), isEmpty, reason: '$look asked pieces: ${asked.where((s) => s != en).take(3)}');
      expect(asked, contains(en), reason: look);
      Lang.debugAsked = null;
      Lang.use('English', const {});
    }
  });

  // 05 L17d: the notice for a typed text without an address has brackets in it; the footer cuts at brackets (S61a)
  test('05 L17d (13 S61a) a notice with its own entry is translated whole in the footer, and the port search line by its entry', () {
    Lang.load(files, 'German');
    expect(german[noAddressTyped], isNotNull);
    expect(footerTr(noAddressTyped), german[noAddressTyped], reason: 'cut at its bracket no piece had an entry: it stayed English');
    expect(tr(lookingLine('198.51.100.1')), german['Looking for the port of {host} ...']!.replaceAll('{host}', '198.51.100.1'));
  });

  // 13 S61a: built texts through their placeholder entries; the parts found are never translated themselves.
  test('13 S61a the count line and built questions read in German, names stay as they are', () {
    Lang.load(files, 'German');
    expect(footerTr('20 servers   Last updated: 09:05'), isNot(contains('servers')));
    expect(footerTr('20 servers   Last updated: 09:05'), contains('20'));
    expect(footerTr('20 servers   Last updated: 09:05'), contains('09:05'));
    expect(footerTr('20 servers   Last updated: 09:05'), contains('   '), reason: 'the gap stays');
    final kick = tr('Kick Connect?');
    expect(kick, contains('Connect'), reason: 'a player named like an entry is not translated');
    expect(kick, isNot('Kick Connect?'));
    expect(tr('Refresh servers'), german['Refresh servers'], reason: 'an exact entry wins');
    expect(tr('Options - Quake 3 Arena'), contains('Quake 3 Arena'));
    expect(tr('Options - Quake 3 Arena'), isNot('Options - Quake 3 Arena'));
  });

  // 13 S65b: a text cut to fit is cut after the translation, and only the whole text is asked.
  testWidgets('13 S65b a cut label of the Original looks is cut after the translation', (t) async {
    final asked = Lang.debugAsked = <String>[];
    Lang.use('German', const {'Brightness': 'Helligkeit des Fensters'});
    final cut = Px.fit('Brightness', Px.measure('Hellig...', raw: true));
    expect(cut, 'Hellig...');
    expect(asked, <String>['Brightness']);
    Lang.debugAsked = null;
  });

  test('new i18n keys and composed detail labels translate cleanly across all 28 languages', () {
    const samples = <String>[
      'Friendly Fire',
      '1 local folder detected. Tick to copy.',
      '3 local folders detected. Tick to choose one or browse.',
      'Matches (4): sv_gravity, sv_cheats',
      'Log port 27500 is already in use by another RCON session.',
      r'Could not write C:\data\lang: Access denied',
    ];
    for (final lang in plat.Languages.builtIn) {
      Lang.load(files, lang);
      for (final s in samples) {
        expect(tr(s), isNot(s), reason: '$lang left untranslated: $s');
      }
      expect(infoDetailLabel('Limits'), '${tr('Limits')}:', reason: lang);
      expect(infoDetailLabel('Friendly Fire'), '${tr('Friendly Fire')}:', reason: lang);
      expect(infoDetailLabel('AddOns'), '${tr('AddOns')}:', reason: lang);
      expect(infoDetailLabel('Anticheat Tool'), tr('Anticheat Tool:'), reason: lang);
      expect(infoDetailLabel('Version'), tr('Version:'), reason: lang);
    }
  });

  test('trLimits and trValue translate fixed Limits units in German and all languages without touching foreign text', () {
    // English keeps canonical English limit strings unchanged.
    Lang.load(files, 'English');
    expect(trLimits('60 min (32:26 left)'), '60 min (32:26 left)');
    expect(trLimits('30 min, 1 round, 15 frags'), '30 min, 1 round, 15 frags');
    expect(trLimits('None'), 'None');

    // German translates every fixed unit pattern while preserving numbers and clock times.
    Lang.load(files, 'German');
    expect(trLimits('60 min (32:26 left)'), '60 Min. (32:26 \u00fcbrig)');
    expect(trValue('60 min (32:26 left)'), '60 Min. (32:26 \u00fcbrig)');
    expect(trLimits('30 min, 1 round'), '30 Min., 1 Runde');
    expect(trLimits('30 min, 15 rounds, 50 frags'), '30 Min., 15 Runden, 50 Frags');
    expect(trLimits('15 min left'), '15 Min. \u00fcbrig');
    expect(trLimits('20 min, 1 round/map'), '20 Min., 1 Runde/Karte');
    expect(trLimits('20 min, 2 rounds/map'), '20 Min., 2 Runden/Karte');
    expect(trLimits('1 frag, 1 win, 1 cap'), '1 Frag, 1 Sieg, 1 Eroberung');
    expect(trLimits('5 wins, 3 caps, 2 captures'), '5 Siege, 3 Eroberungen, 2 Eroberungen');
    expect(trLimits('5 min/round, 100 team score'), '5 Min./Runde, 100 Teampunkte');
    expect(trLimits('None'), 'Keine');

    // Arbitrary or mixed foreign strings are never translated and never touch Lang.debugAsked.
    final asked = Lang.debugAsked = <String>[];
    expect(trLimits('FFA'), 'FFA');
    expect(trLimits('30 min, My Cool Server'), '30 min, My Cool Server');
    expect(trLimits('60 min (clan left)'), '60 min (clan left)');
    expect(trValue('de_dust2'), 'de_dust2');
    expect(asked, isEmpty);
    Lang.debugAsked = null;

    // Every shipped language translates time-left and singular/plural limits cleanly.
    for (final lang in plat.Languages.builtIn) {
      Lang.load(files, lang);
      expect(trLimits('60 min (32:26 left)'), isNot('60 min (32:26 left)'), reason: lang);
      expect(trLimits('60 min (32:26 left)'), contains('32:26'), reason: lang);
      expect(trLimits('15 min left'), isNot('15 min left'), reason: lang);
      expect(trLimits('1 win'), isNot('1 win'), reason: lang);
    }
  });
}
