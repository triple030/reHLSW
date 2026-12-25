// Settings fuzzing: every settings key the code reads, set to hostile values (hand edited, from another
// version, broken): the program starts, every skin draws, nothing throws (13 S9, S15: bad values are the default or
// clamped). Keys are taken from the sources, so a new key is covered without editing this test.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show isListedGame;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'journey_support_a.dart' show setLook, warmLooks;
import 'skins_support.dart' show retroThemes;
import 'support.dart';

/// Every key read or written in the app and the platform package; prefix keys (`srv.game.` ...) get suffixes 0 to 3.
Set<String> keysForProbe() => _keys();

Set<String> _keys() {
  final rx = RegExp(r"""(?:get|getBool|getInt|intOf|boolOf|choiceOf|onUnless0|set|setBool)\('([a-z][A-Za-z0-9_.]*)(\$?)""");
  final out = <String>{};
  for (final dir in ['lib', '../packages/rehlsw_platform/lib']) {
    for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in rx.allMatches(f.readAsStringSync())) {
        final k = m.group(1)!;
        if (m.group(2)!.isNotEmpty || k.endsWith('.')) {
          for (var i = 0; i < 4; i++) {
            out.add('${k.endsWith('.') ? k : '$k.'}$i');
          }
        } else {
          out.add(k);
        }
      }
    }
  }
  // the keys table of 13 and the keys read through helpers (skin, colours, window sizes, sidebar)
  for (final d in plat.keyTable) {
    out.add(d.key.endsWith('.') ? '${d.key}servers' : d.key);
  }
  out.addAll(const <String>[
    'ui.skin', 'ui.theme', 'ui.bright', 'ui.density', 'ui.text', 'ui.colour.base', 'ui.colour.hue', 'ui.colour.brightness',
    'ui.colour.intensity', 'ui.colour.buttons', 'srv.sidebar', 'srv.filters', 'srv.info', 'srv.rcon', 'srv.sort', 'srv.mru',
    'srv.f.latency', 'win.servers', 'win.games', 'win.info', 'win.settings', 'games.open', 'lib.found',
  ]);
  return out;
}

const List<String> _hostile = <String>[
  '',
  '-1',
  '99999999999999999999',
  'NaN',
  '1e309',
  ' 1 ',
  '0x10',
  '\u001f',
  'Quake 3 Arena\u001f',
  '\u001fcstrike',
  'Quake 3 Arena\u001f..\\..\\Windows',
  'x\ty\nz\r\n',
  '\u0000\u202e\ud800',
  'Graphite',
  '2003 (default)',
  '|||,,,\t\t\n\n',
  'reHLSW Bright',
  'Quake 3 Arena\t99999999999999',
];

void main() {
  final keys = _keys();

  test('the keys come from the sources', () {
    expect(keys.length, greaterThan(80));
    expect(keys, containsAll(<String>['ui.skin', 'srv.game.0', 'srv.mru', 'games.pinned', 'srv.f.latency']));
  });

  test('13 S15b: a recent use whose time no date can hold is left out, the start goes on', () {
    for (final at in const <String>['99999999999999', '-99999999999999', '9223372036854775807', '-9223372036854775808', '8640000000001']) {
      final other = catalog.games.firstWhere((g) => isListedGame(g) && g.name != 'Quake 3 Arena').name;
      final s = plat.Settings()..set('srv.mru', '$other\t$at\nQuake 3 Arena\t1700000000');
      final m = ServersModel(catalog: catalog, net: FakeNet(), settings: s, fs: plat.MemFs(), userDir: '/user', now: () => DateTime.utc(2026, 12, 9));
      // the uses written again: the readable line stays, the other one is gone
      m.used('Quake 3 Arena');
      expect(s.get('srv.mru').split('\n').map((l) => l.split('\t').first), <String>['Quake 3 Arena'], reason: at);
      m.dispose();
    }
  });

  testWidgets('journeys A: the pictures of every look load first', warmLooks);

  for (final skin in const ['reHLSW', '2003', '2005', '2007', 'Tiger', ...retroThemes]) {
    testWidgets('every key set to hostile values starts and draws: $skin', (t) async {
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = const Size(1200, 744);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final errors = <String>[];
      for (var v = 0; v < _hostile.length; v++) {
        final settings = plat.Settings();
        for (final k in keys) {
          // a long value too: 64 KiB is the most the reader keeps (13 S15)
          settings.set(k, v == 0 ? 'a' * 65536 : _hostile[v]);
        }
        // the store's own reader on the same values (round trip through the file)
        final fs = plat.MemFs();
        final store = plat.SettingsStore(fs: fs, dir: '/user', errorLine: (_) {})..current = settings;
        store.saveNow();
        store.load();
        try {
          final ui = UiSettings(store.current);
          if (skin != 'reHLSW') {
            setLook(ui, skin);
          }
          final m = ServersModel(catalog: catalog, net: FakeNet(), settings: store.current, fs: plat.MemFs(), userDir: '/user');
          await t.pumpWidget(
            RehlswApp(ui: ui, model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem()),
          );
          await t.pump();
          await t.pump(const Duration(milliseconds: 100));
          for (final tab in ServersTab.values) {
            m.setTab(tab);
            await t.pump();
          }
          final e = t.takeException();
          if (e != null) {
            errors.add('value ${v == 0 ? '64 KiB' : _hostile[v].codeUnits}: $e');
          }
          m.dispose();
        } on Object catch (e) {
          errors.add('value ${v == 0 ? '64 KiB' : _hostile[v].codeUnits}: threw $e');
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      }
      expect(errors, isEmpty, reason: errors.join('\n'));
    });
  }
}
