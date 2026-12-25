// Journeys, charter 6: the Settings window as a user meets it, on a profile that lives across program
// starts. Every control is driven by clicks in the window the program builds (its own view); what a choice wrote is
// read back from settings.json and by a new start.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show shipped;
import 'journey_state_test.dart' show key;
import 'journey_support_a.dart';
import 'journey_support_b.dart' show coreRig, runScan;
import 'min_width_text_test.dart' show cutLabels, loadRealFonts, overlaps;
import 'support.dart';

SettingsController ctlOf(WidgetTester t) => t.widget<SettingsWindow>(find.byType(SettingsWindow)).ctl;

/// The text field with the key [k]: the field itself or the one inside the keyed part.
Finder editOf(String k) {
  final self = find.byWidgetPredicate((w) => w is EditableText && w.key == ValueKey<String>(k));
  return self.evaluate().isNotEmpty ? self : find.descendant(of: key(k), matching: find.byType(EditableText));
}

Future<void> click(WidgetTester t, String k) async {
  await t.tap(key(k), warnIfMissed: false);
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// A profile whose language folder holds the shipped German file (13 S64 copies it there at start).
Profile germanProfile() {
  final p = Profile();
  p.fs.mkdirs('/user/lang');
  p.fs.write('/user/lang/German.txt', File('../data/lang/German.txt').readAsBytesSync());
  return p;
}

/// The files under app/lib and the core that name [text], the Settings window and its controller left out: who but
/// Settings itself reads what Settings writes.
List<String> readersOf(String text) => <String>[
  for (final dir in const <String>['lib', '../packages/rehlsw_core/lib'])
    for (final f in Directory(dir).listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.dart') &&
          !f.path.replaceAll(r'\', '/').contains('/ui/settings/') &&
          !f.path.endsWith('settings_controller.dart') &&
          f.readAsStringSync().contains(text))
        f.path.replaceAll(r'\', '/'),
];

/// Cut labels, controls over each other and layout errors of the Settings window on every page, at every size preset,
/// at the text [step].
Future<List<String>> settingsFaults(WidgetTester t, Profile p, ServersModel m, UiSettings ui, int step) async {
  final out = <String>[];
  p.settings.zoomStep = step;
  for (final preset in plat.SizePreset.all) {
    ui.setPreset(preset);
    for (final tab in SettingsTab.values) {
      await pumpSettingsView(t, m, ui);
      ctlOf(t).tab = tab;
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      final ex = t.takeException();
      for (final s in <String>[if (ex != null) 'layout error: ${'$ex'.split('\n').first}', ...cutLabels(t), ...overlaps(t)]) {
        out.add('${preset.name}, step $step, ${tab.label}: $s');
      }
    }
  }
  return out;
}

void main() {
  testWidgets('journeys A: the pictures and fonts of every look load first', (t) async {
    await warmLooks(t);
    await t.runAsync(loadRealFonts);
  });
  tearDown(() => Lang.use('English', const {}));

  for (final look in journeyLooks) {
    testWidgets('13 S19, S11 ($look): Interface choices persist immediately; Apply confirms and a new start shows them', (t) async {
      final p = Profile();
      var (m, ui) = p.start();
      setLook(ui, look);
      p.exit(m);
      await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);

      Future<void> change() async {
        await chooseIn(t, 'settings:start-window', 'Games');
        await click(t, 'settings:close-on-launch');
      }

      (String, bool) drafts() {
        final c = ctlOf(t);
        return (c.startWindow, c.closeOnLaunch);
      }

      (String?, String?) disk() {
        final d = p.onDisk();
        return (d['app.startWindow'], d['app.closeOnLaunch']);
      }

      await change();
      expect(drafts(), ('Games', true), reason: 'the window shows the choices');
      expect(disk(), ('Games', '1'), reason: 'Start Window and Close on launch save immediately');
      await click(t, 'settings:close');
      await closeApp(t);

      // the window opened again: the stored values are kept
      await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);
      expect(drafts(), ('Games', true));
      expect(t.widget<ChoiceBox>(key('settings:start-window')).value, 'Games');
      await click(t, 'settings:apply');
      expect((ctlOf(t).note, ctlOf(t).noteError), ('Settings saved.', false));
      expect(disk(), ('Games', '1'), reason: '13 S11: Apply writes at once, no batch time');
      await closeApp(t);

      (m, ui) = p.start();
      expect(lookOf(ui), look);
      await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);
      expect(drafts(), ('Games', true), reason: 'a new start');
      expect(t.widget<ChoiceBox>(key('settings:start-window')).value, 'Games');
      await closeApp(t);
    });
  }

  for (final look in const <String>['reHLSW', 'Windows XP Silver']) {
    testWidgets('13 S65, S65d ($look): German chosen in Settings shows at once and is kept for the next start', (t) async {
      final p = germanProfile();
      var (m, ui) = p.start();
      setLook(ui, look);
      await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);
      expect(ctlOf(t).languages.map((l) => l.key), containsAll(<String>['English', 'German']));
      await click(t, 'settings:lang:German');
      expect((Lang.key, ctlOf(t).language), ('German', 'German'), reason: '13 S65: at once');
      expect(tr('Settings'), 'Einstellungen');
      if (look == 'reHLSW') {
        expect(find.text('Einstellungen'), findsWidgets, reason: 'the open window reads German');
      }
      expect(p.diskSettings().language, isNot('German'), reason: 'written with the batch (13 S11), not at the click');
      await t.runAsync(p.idle);
      expect(p.diskSettings().language, 'German', reason: '13 S65d: saved without Apply, as a skin is');
      await click(t, 'settings:apply');
      expect(p.diskSettings().language, 'German');
      await closeApp(t);
      (m, ui) = p.start();
      expect(p.settings.language, 'German');
      await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);
      expect(ctlOf(t).language, 'German');
      await closeApp(t);
    });
  }

  // J-44. A click on a language changes every open window at once (13 S65) and is written by the click itself, as
  // skin, theme, size and colours are (13 S65d): the language on screen and the saved one never differ once the window
  // is closed.
  testWidgets('J-44 13 S65d: after Settings closed without Apply the language on screen is the saved one, as for every choice that shows at once', (t) async {
    final p = germanProfile();
    final (m, ui) = p.start();
    await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);
    await click(t, 'settings:lang:German');
    expect(Lang.key, 'German');
    await click(t, 'settings:close');
    await closeApp(t);
    await t.runAsync(p.idle);
    p.exit(m);
    final saved = p.diskSettings().language.isEmpty ? 'English' : p.diskSettings().language;
    expect(Lang.key, saved, reason: 'the windows read ${Lang.key}, settings.json says $saved: the next start is $saved again');
    expect(saved, 'German');

    // the other choices of the window that show at once: closed without Apply, the file holds what the windows show
    final (m2, ui2) = p.start();
    await pumpSettingsView(t, m2, ui2, saveNow: p.store.saveNow);
    final ctl = ctlOf(t)
      ..selectSkin('2005')
      ..selectDensity(plat.SizePreset.large)
      ..setSmoothWindows(true);
    await t.pump();
    await closeApp(t);
    ctl.ui
      ..setSkin('reHLSW')
      ..setTheme('reHLSW Bright')
      ..setColourValues(ctl.ui.colourValues.copyWith(hue: 200))
      ..stepText(2);
    await t.runAsync(p.idle);
    final shown = (ui2.skin, ui2.theme, ui2.preset, ui2.smoothWindows, ui2.textStep, ui2.colourValues.hue.round());
    expect(shown, ('reHLSW', UiSettings.custom, plat.SizePreset.large, true, 2, 200));
    final (_, ui3) = p.start();
    expect((ui3.skin, ui3.theme, ui3.preset, ui3.smoothWindows, ui3.textStep, ui3.colourValues.hue.round()), shown, reason: 'a new start without Apply and without a clean end');
  });

  for (final look in journeyLooks) {
    testWidgets('13 S19c, 03 rule 48 ($look): the Steam Web API key: no input under the reHLSW lists, a wrong key refused, a right one only in the protected store', (t) async {
      const good = '0123456789abcdef0123456789ABCDEF';
      final p = Profile();
      final (m, ui) = p.start();
      setLook(ui, look);
      final store = MemStore();
      await pumpSettingsView(t, m, ui, store: store, saveNow: p.store.saveNow);
      final ctl = ctlOf(t);
      await click(t, 'settings-tab:masters');
      expect(ctl.tab, SettingsTab.masters);

      // the first row of the old list of 2005 and 2007 (it draws its rows itself)
      Future<void> firstRow() async {
        await t.tapAt(t.getRect(key('settings:masters-list')).topLeft + const Offset(40, 12));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      }

      Future<void> chooseSteam() async {
        if (key('settings:master-game:steam:all').evaluate().isNotEmpty) {
          await click(t, 'settings:master-game:steam:all');
        } else {
          await t.enterText(editOf('settings:masters-filter'), 'Steam (all');
          await t.pump();
          await firstRow();
        }
      }

      expect(key('settings:masters-service'), findsNothing, reason: look);
      await chooseSteam();
      expect(ctl.selectedMaster.isSteamAll, isTrue);

      for (final bad in const <String>['abc', '${good}0', 'G123456789abcdef0123456789ABCDEF', '0123456789abcdef 0123456789ABCDE', 'https://steamcommunity.com/dev/apikey']) {
        await t.enterText(editOf('settings:masters-edit'), bad);
        await click(t, 'settings:masters-apply');
        expect((ctl.note, ctl.noteError), ('Steam Web API key must be 32 hex characters.', true), reason: bad);
        expect(store.data, isEmpty, reason: bad);
      }
      await t.enterText(editOf('settings:masters-edit'), '  $good ');
      await click(t, 'settings:masters-apply');
      expect((ctl.note, ctl.noteError), ('Steam Web API key saved.', false));
      expect(store.data, <String, String>{'steam.key': good});
      await t.runAsync(p.idle);
      p.exit(m);
      // no file of the profile holds the key
      for (final name in p.fs.list('/user')) {
        final bytes = p.fs.read('/user/$name', max: 1 << 22);
        if (bytes != null) {
          expect(utf8.decode(bytes, allowMalformed: true).toLowerCase(), isNot(contains(good.toLowerCase())), reason: name);
        }
      }
      await closeApp(t);

      // the window opened again: the key is back in its field, an empty field clears it
      await pumpSettingsView(t, m, ui, store: store, saveNow: p.store.saveNow);
      await click(t, 'settings-tab:masters');
      await chooseSteam();
      expect(ctlOf(t).selectedMaster.isSteamAll, isTrue);
      expect(t.widget<EditableText>(editOf('settings:masters-edit')).controller.text, good);
      expect(t.widget<EditableText>(editOf('settings:masters-edit')).obscureText, isTrue, reason: 'the key is never readable on screen');
      await t.enterText(editOf('settings:masters-edit'), '');
      await click(t, 'settings:masters-apply');
      expect(ctlOf(t).note, 'Steam Web API key cleared.');
      expect(store.data, isEmpty);
      await closeApp(t);
    });
  }

  // J-45. Settings > Master Servers lets the user type the master servers of a game, checks them (Check connection) and
  // answers "Master servers saved for Quake 3 Arena." (13 S19e): the page writes the slot into `masters:` of
  // games_user.yml (03 rule 61), checked by rule 62, and the scans ask it (03 rule 61a).
  testWidgets('J-45 13 S19e, 03 rule 61a, 62: master servers saved in Settings > Master Servers are what the scans ask; anything else is refused', (t) async {
    final fs = plat.MemFs();
    String? userFile() {
      final b = fs.read('/user/games_user.yml', max: 1 << 20);
      return b == null ? null : utf8.decode(b);
    }

    // the catalog as the program has it: the shipped files and the user's, read again after a write (01 rule 11c)
    Catalog build() => Catalog.build(MapCatalogFiles(shipped, <String, String>{'games_user.yml': ?userFile()}));
    final cat = build();
    SettingsController.reloadGames = () => cat.reload(build());
    addTearDown(() => SettingsController.reloadGames = null);
    final r = coreRig(cat);
    final m = ServersModel(catalog: cat, net: r.net, settings: plat.Settings()..set('ui.density', 'compact'), fs: fs, userDir: '/user');
    final ui = UiSettings(m.settings);
    const q3 = 'Quake 3 Arena';
    final builtIn = <String>{for (final x in cat.masterLists['dpmaster']!) x.split('/').first};

    await pumpSettingsView(t, m, ui);
    var ctl = ctlOf(t);
    await click(t, 'settings-tab:masters');
    expect(ctl.selectedMaster.def?.key, 'quake3');
    expect(t.widget<EditableText>(editOf('settings:masters-edit')).controller.text, contains(builtIn.first), reason: 'the built-in list shows');

    // one bad entry and nothing is saved
    for (final (typed, said) in <(String, String)>[
      ('master.example.org:27950, not a host !!, 198.51.100.1:27950', '"not a host !!" is not a master server address.'),
      ('198.51.100.1:99999', '"198.51.100.1:99999" is not a master server address.'),
      ('https://master.example.org/list', '"https://master.example.org/list" is not a master server address.'),
      (<String>[for (var i = 0; i < 21; i++) 'm$i.example.org'].join(', '), 'At most 20 master servers.'),
    ]) {
      await t.enterText(editOf('settings:masters-edit'), typed);
      await click(t, 'settings:masters-apply');
      expect((ctl.note, ctl.noteError), (said, true));
      expect(userFile(), isNull, reason: typed);
    }

    await t.enterText(editOf('settings:masters-edit'), 'master.example.org:27950, 198.51.100.1');
    await click(t, 'settings:masters-apply');
    expect((ctl.note, ctl.noteError), ('Master servers saved for Quake 3 Arena.', false));
    expect(userFile(), 'masters:\n  dpmaster:\n    - master.example.org:27950\n    - 198.51.100.1\n', reason: '03 rule 61: the slot of games_user.yml');
    expect(m.settings.ini.keys.where((k) => k.startsWith('masters.')), isEmpty, reason: 'no second home in the settings');
    expect(cat.problems, isEmpty);
    await closeApp(t);

    // the next scan of the game asks them, and only them; Server sources lists them
    expect(m.sourcesOf(q3), <String>['master.example.org', '198.51.100.1']);
    await runScan(t, r.clock, m, () => m.chooseGame(q3));
    expect(r.fake.lookups.toSet(), <String>{'master.example.org'}, reason: 'the built-in masters are not asked');
    expect(<String>{for (final e in r.fake.sentTo) '${e.host}:${e.port}'}, <String>{'198.51.100.1:27950'}, reason: 'the entry without a port: the port of the list');
    expect(<String>[for (final s in m.internetList!.sources) s.name], unorderedEquals(<String>['master.example.org', '198.51.100.1']));

    // the window opened again shows them; Default takes the slot out and the built-in list is asked again
    await pumpSettingsView(t, m, ui);
    ctl = ctlOf(t);
    await click(t, 'settings-tab:masters');
    expect(t.widget<EditableText>(editOf('settings:masters-edit')).controller.text, 'master.example.org:27950, 198.51.100.1');
    await click(t, 'settings:masters-default');
    expect((ctl.note, ctl.noteError), ('Restored default master servers.', false));
    expect(userFile(), isNot(contains('dpmaster')));
    await closeApp(t);
    r.fake.lookups.clear();
    m.net.clearMasters();
    await runScan(t, r.clock, m, () => unawaited(m.refreshAll()));
    expect(r.fake.lookups.toSet(), builtIn);
    m.dispose();
  });

  test('J-45 13 S19e: the user\'s lines of games_user.yml stay; a broken file is named and left alone; a game without a list takes no entries (03 rule 63)', () {
    const mine = '# my games\ngames:\n  hut:\n    title: Hut Fabric\n    query:\n      family: q3\n      lan-ports: 29070\n';
    final fs = plat.MemFs()..write('/data/games_user.yml', utf8.encode(mine));
    String text() => utf8.decode(fs.read('/data/games_user.yml', max: 1 << 20)!);
    final cat = Catalog.build(MapCatalogFiles(shipped, const <String, String>{'games_user.yml': mine}));
    // the data folder is not the folder of the settings in a portable program (13 S36a)
    SettingsController.gamesDir = '/data';
    addTearDown(() => SettingsController.gamesDir = '');
    SettingsController ctlFor(String game) => SettingsController(ui: UiSettings(plat.Settings()), catalog: cat, fs: fs, userDir: '/user', masterGame: game);

    final ctl = ctlFor('quakeworld');
    expect(ctl.selectedMasterSlot?.id, 'qwm');
    ctl.applyMasters('qw.example.org:27000\nqw.example.org:27000, QW.example.org:27000');
    expect((ctl.note, ctl.noteError), ('Master servers saved for ${ctl.selectedMaster.name}.', false));
    expect(text(), '$mine\nmasters:\n  qwm:\n    - qw.example.org:27000\n', reason: 'every line of the user stays, an entry twice is one');
    expect(fs.exists('/user/games_user.yml'), isFalse);
    // typed as the built-in list: nothing of the user's is kept
    ctl.applyMasters(ctl.selectedMasterSlot!.defaults.map(masterShow).join(', '));
    expect(text(), isNot(contains('qwm')));

    // a game whose family has no own slot (03 rule 63) has no list: nothing to edit, nothing written
    final hut = ctlFor('farcry');
    expect(hut.selectedMaster.def?.key, 'farcry');
    expect((hut.selectedMasterSlot, hut.masterProtocolNote), (null, 'This game has no master server list.'));
    final before = text();
    hut.applyMasters('master.example.org:27950/68');
    expect((hut.note, hut.noteError), ('Master list for this game is not editable.', true));
    expect(text(), before);
    // the own Quake 3 engine game takes its own list (03 rule 63a): test `own_slot_scan_test`
    final own = ctlFor('hut');
    expect(own.selectedMasterSlot?.id, 'game:hut');
    own.dispose();

    // a file that is no YAML: named, never written over
    const broken = 'games:\n  mygame:\n    name: "My game\n   bad indent: [\n';
    fs.write('/data/games_user.yml', utf8.encode(broken));
    ctl.applyMasters('qw.example.org:27000');
    expect(ctl.noteError, isTrue);
    expect(ctl.note, startsWith('games_user.yml has a problem (line 3, character '));
    expect(text(), broken);
    for (final c in <SettingsController>[ctl, hut]) {
      c.dispose();
    }
  });

  test('J-45 03 rule 62, 64: Check connection asks only what is a master server address', () async {
    final asked = <String>[];
    final ctl = SettingsController(
      ui: UiSettings(plat.Settings()),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      testMasterEntryFn: (d, slot, entry) async {
        asked.add(entry);
        return MasterProbeResult(master: entry, ip: '198.51.100.1', port: 27950, ok: true, count: 3, ms: 20);
      },
    );
    await ctl.testMasters('master.example.org:27950, not a host !!, 198.51.100.1:99999, master.example.org:27950');
    expect(asked, <String>['master.example.org/27950'], reason: 'the rest goes nowhere');
    expect(ctl.masterLog.where((l) => l.contains('not a master server address')), hasLength(2));
    expect(ctl.masterLog.last, '1 of 1 master server answered.');
    asked.clear();
    await ctl.testMasters('!!');
    expect(asked, isEmpty, reason: 'a broken entry is not replaced by the built-in list without a word');
    ctl.dispose();
  });

  // J-46. The Interface page of every look has no "New Private Message" switches and no "Content packs..." button;
  // `notify.toast` and `notify.blink` have no reader outside the page.
  testWidgets('J-46 13 S19f: Settings has no New Private Message switches and no Content packs button; their keys are not kept; what Apply writes is read by the program', (t) async {
    const gone = <String>['settings:notify-toast', 'settings:notify-blink', 'settings:content-packs'];
    for (final look in <String>[...journeyLooks, '2003', '2007']) {
      final p = Profile();
      // a profile whose file still holds the dropped keys
      p.fs.write('/user/settings.json', utf8.encode('{"Ini": {"notify.toast": "0", "notify.blink": "0", "masters.custom.dpmaster": "x", "app.startWindow": "Games"}}'));
      final (m, ui) = p.start();
      setLook(ui, look);
      await pumpSettingsView(t, m, ui, saveNow: p.store.saveNow);
      for (final k in gone) {
        expect(key(k), findsNothing, reason: '$look: $k');
      }
      for (final text in const <String>['New Private Message', 'NEW PRIVATE MESSAGE', 'Content packs...']) {
        expect(find.text(text), findsNothing, reason: look);
      }
      expect(ctlOf(t).startWindow, 'Games', reason: 'the rest of the old file is read');
      await click(t, 'settings:apply');
      final disk = p.onDisk();
      expect(disk.keys.where((k) => k.startsWith('notify.toast') || k.startsWith('notify.blink') || k.startsWith('masters.custom.')), isEmpty, reason: '$look: dropped keys are not written again (13 S10a)');
      // every key Apply wrote has a reader outside the Settings window
      final dead = <String>[
        for (final k in disk.keys)
          if (k.startsWith('app.') && readersOf(k).isEmpty) k,
      ];
      expect(dead, isEmpty, reason: '$look: written by Apply, read by nothing');
      expect(disk.keys, containsAll(<String>['app.startWindow', 'app.closeOnLaunch']));
      await closeApp(t);
    }
  });

  testWidgets('13 S31, S75 (reHLSW): the Settings window at the smallest text step and step 0, every size preset, every page: no cut label', (t) async {
    // the real fonts: the widths are measured (also when this test runs alone)
    await t.runAsync(loadRealFonts);
    final p = Profile();
    final (m, ui) = p.start();
    final faults = <String>[
      for (final step in <int>[p.settings.chatFont.range.min, 0]) ...await settingsFaults(t, p, m, ui, step),
    ];
    expect(faults, isEmpty, reason: faults.join('\n'));
    await closeApp(t);
  });

  // J-47. The text step is one for the whole program (13 S31, Ctrl+Plus). The pages of the Settings window grow with
  // the step, so the window has the size of its page (13 S19g): a fixed 580 x 590 would cut labels from step 1 and run
  // rows out of the window from step 4.
  testWidgets('J-47 13 S31, S19g (reHLSW): the Settings window at every text step above 0, every size preset, every page: no cut label', (t) async {
    // the real fonts: the widths are measured (also when this test runs alone)
    await t.runAsync(loadRealFonts);
    final p = Profile();
    final (m, ui) = p.start();
    final faults = <String>[
      for (var step = 1; step <= p.settings.chatFont.range.max; step++) ...await settingsFaults(t, p, m, ui, step),
    ];
    expect(faults, isEmpty, reason: faults.join('\n'));
    await closeApp(t);
  });

  for (final look in const <String>['reHLSW Retro', 'Windows XP Silver', '2005']) {
    testWidgets('J-47 13 S31, S19g ($look): the Settings window at the text steps 1, 2, 6 and the largest: no cut label', (t) async {
      // the pictures of the looks are loaded by the first test of this file (never here: after other windows it hangs)
      await t.runAsync(loadRealFonts);
      final p = Profile();
      final (m, ui) = p.start();
      setLook(ui, look);
      final faults = <String>[
        for (final step in <int>[1, 2, 6, p.settings.chatFont.range.max]) ...await settingsFaults(t, p, m, ui, step),
      ];
      expect(faults, isEmpty, reason: faults.join('\n'));
      await closeApp(t);
    });
  }

  testWidgets('J-47 J-43 13 S19g: the window is opened with the size of its page and asks the runner for it when the text step or the look changes', (t) async {
    final p = Profile();
    final (m, ui) = p.start();
    final asked = <Size>[];
    await pumpSettingsView(t, m, ui);
    expect(SettingsWindow.visibleSizeFor(ui), SettingsWindow.defaultSize);
    expect(t.getSize(key('settings-window')), SettingsWindow.defaultSize);
    runnerGivesSizes(t, asked: asked);
    // Ctrl+Plus twice while the window is open
    ui.stepText(2);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final z = (11 + ui.textPx) / 11;
    expect(
      asked,
      <Size>[Size((SettingsWindow.defaultSize.width * z).ceilToDouble(), (SettingsWindow.defaultSize.height * z).ceilToDouble())],
      reason: 'asked once, larger than the design by the growth of the text',
    );
    expect(t.getSize(key('settings-window')), asked.single);
    expect(<String>[...cutLabels(t), ...overlaps(t)], isEmpty);
    // back at step 0 the design size; below it never smaller
    ui.resetText();
    await t.pump();
    ui.stepText(-1);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(asked.sublist(1), <Size>[SettingsWindow.defaultSize], reason: 'step -1 keeps the design size: nothing asked again');
    // the old windows keep their sizes at every step
    ui.stepText(4);
    setLook(ui, '2003');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(asked.last, SettingsWindow.visibleSizeFor(ui));
    expect(SettingsWindow.openSizeFor(ui).width, 560);
    await closeApp(t);
    // the Servers window opens it with that size (the program's one opener)
    expect(File('lib/ui/servers/servers_window.dart').readAsStringSync(), contains('SettingsWindow.openSizeFor(_ui),'));
  });
}
