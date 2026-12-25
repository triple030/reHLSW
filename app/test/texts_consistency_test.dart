// Design rules T2 to T6 (docs/spec/design-rules.md, Texts): one name for one thing. The labels of the menus, buttons
// and tools that are bound to an action id are read from the action tables and from the sources of the Servers window
// shells; an action with two names fails unless a spec rule pins the two (the table below names the rule).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/tray_menu.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

/// A label without the dots that say a window follows (T5): "Settings..." and "Settings" are one name.
String nameOf(String label) => label.endsWith('...') ? label.substring(0, label.length - 3) : label;

/// The actions of the Servers window that two or more looks offer: the callback a shell binds a label to is the id.
/// Double names a rule pins, each with its rule; every other action has one name.
const Map<String, (Set<String>, String)> pinned = <String, (Set<String>, String)>{
  'onAddServer': ({'Add a server', 'Multi Server Insert'}, '13 S100c: the old word of the Retro menu'),
  'onLists': ({'Lists', 'Manage lists', 'Properties'}, '13 S100c: Retro lists manager entries'),
  'onRconToggle': ({'Rcon', 'Rcon Section', 'Toggle Rcon Section'}, '13 S100c, S100j'),
  'onInfoToggle': ({'Preview', 'Toggle Preview'}, '13 S100c, S100j, 06 S0b'),
  'onGames': ({'Games'}, '13 S100j, S100m'),
};

/// The shells of the Servers window: every look's menus, buttons and tools.
const List<String> shells = <String>[
  'lib/ui/servers/classic_servers.dart',
  'lib/ui/servers/retro_servers.dart',
  'lib/ui/servers/toolbar.dart',
];

/// label and action of every `MenuEntry('L', ... onTap: [widget.]onX)`, `RetroTool(id, n, icon, 'L', [widget.]onX`,
/// `SkinButton(label: 'L', ... onTap: ... onX)` and `button('L', icon, onX` of [src].
Iterable<(String, String)> bound(String src) sync* {
  final forms = <RegExp>[
    RegExp(r"MenuEntry\('([^']+)'[^\n]*?onTap: (?:widget\.)?(on[A-Z]\w+)\b"),
    RegExp(r"RetroTool\('[a-z]+', \d+, RehlswIcon\.\w+, '([^']+)', (?:widget\.)?(on[A-Z]\w+)\b"),
    RegExp(r"SkinButton\(label: '([^']+)'[^\n]*?onTap: [^\n]*?\b(on[A-Z]\w+)\b"),
    RegExp(r"\bbutton\('([^']+)', RehlswIcon\.\w+, (on[A-Z]\w+)\b"),
  ];
  for (final f in forms) {
    for (final m in f.allMatches(src)) {
      yield (m[1]!, m[2]!);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('design rules T2, 08 G0f: a game action has one name; the four double names of the two menus are the owner\'s', () {
    // the row menu of the Games window (08 G0) against the game menu of the Servers window (05 L28)
    final acts = <String>{...gameActs(config: true), ...gameMenuActs(config: true)}..remove('');
    final doubles = <String>{
      for (final a in acts)
        if (nameOf(gameMenuName(a)) != nameOf(a)) '$a / ${gameMenuName(a)}',
    };
    expect(doubles, <String>{
      'Options... / Game options...',
      'Add Desktop Shortcut / Add desktop shortcut',
      'Install Client... / Install client...',
    }, reason: 'findings L-14: the owner decides these three; a new double name is a defect, a settled one leaves this list');
    // one action, one constant: no two actions share a label in a menu
    for (final menu in <List<String>>[gameActs(config: true, update: '1.2'), gameMenuActs(config: true, update: '1.2')]) {
      final labels = <String>[for (final a in menu) if (a.isNotEmpty) gameMenuName(a)];
      expect(labels.toSet().length, labels.length, reason: 'a label twice in $labels');
    }
  });

  test('design rules T2, 13 S100n: every action of the Servers window shells has one name in every look', () {
    final names = <String, Set<String>>{};
    for (final path in shells) {
      for (final (label, action) in bound(File(path).readAsStringSync())) {
        (names[action] ??= <String>{}).add(nameOf(label));
      }
    }
    // the scan sees the shells (a broken pattern would pass everything)
    expect(names['onConnect'], <String>{'Connect'});
    expect(names['onQuickRefresh'], <String>{'Quick refresh'});
    expect(names['onRefreshAll'], <String>{'Refresh all'});
    expect(names['onProperties'], <String>{'Server info'});
    expect(names.length, greaterThan(12));
    final bad = <String>[];
    for (final e in names.entries) {
      final pin = pinned[e.key];
      if (pin != null) {
        if (!(e.value.length == pin.$1.length && e.value.containsAll(pin.$1))) {
          bad.add('${e.key}: ${e.value} (pinned: ${pin.$1}, ${pin.$2})');
        }
      } else if (e.value.length > 1) {
        bad.add('${e.key}: ${e.value}');
      }
    }
    expect(bad, isEmpty, reason: 'one action, two names');
    expect(pinned.keys.where((k) => !names.containsKey(k)), isEmpty, reason: 'a pinned action the shells no longer have');
  });

  test('design rules T3: the join action is Connect, nowhere Join Game', () {
    final bad = <String>[];
    final dirs = <String>['lib', '../packages/rehlsw_core/lib'];
    for (final d in dirs) {
      for (final f in Directory(d).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final src = f.readAsStringSync();
        final name = f.uri.pathSegments.last;
        if (src.contains("'Connect to server'") || src.contains("'Connect...'") || src.contains("'Join'") || src.contains("'Join Game'")) {
          bad.add(name);
        }
      }
    }
    expect(bad, isEmpty, reason: 'a second name of the join action');
  });

  test('design rules T5: the shortcuts the Retro menus show work, each once (13 S100b)', () {
    final src = File('lib/ui/servers/retro_servers.dart').readAsStringSync();
    final shown = <String>[for (final m in RegExp(r"shortcut: '([^']+)'").allMatches(src)) m[1]!];
    expect(shown.toSet().length, shown.length, reason: 'a shortcut twice: $shown');
    String key(String s) => s.startsWith('Ctrl+') ? 'key${s.substring(5)}' : s.toLowerCase();
    expect(src.contains('!commandPressed'), isTrue, reason: 'Retro shortcut handler must check Ctrl');
    expect(File('lib/core/host_caps.dart').readAsStringSync().contains('isControlPressed'), isTrue, reason: 'commandPressed is Ctrl');
    for (final s in shown) {
      // Ctrl+A is the list's own key (05 L31); F5 and F6 the window's in every look (05 L2f, tabs_keys_test)
      final where = s == 'Ctrl+A'
          ? File('lib/ui/servers/server_list.dart').readAsStringSync()
          : (s == 'F5' || s == 'F6' ? File('lib/ui/servers/servers_window.dart').readAsStringSync() : src);
      final needle = 'LogicalKeyboardKey.${key(s)}';
      expect(where.contains(needle), isTrue, reason: '$s is shown and not bound');
    }
  });

  test('design rules T2, 13 S45: the tray menu names the windows as the program does', () {
    // by id: the windows carry the names of the nav bar and the menus; outside a window Exit names the program (S45c)
    expect(
      <String, Object?>{for (final e in trayMenu()) if (e['id'] != '') '${e['id']}': e['label']},
      <String, Object?>{'open': 'Open reHLSW', 'games': 'Games', 'servers': 'Servers', 'settings': 'Settings', 'exit': 'Exit reHLSW'},
    );
  });

  group('design rules T6, 05 L23a, L30f: a count of one in the singular, in every language', () {
    late plat.Languages files;
    setUpAll(() {
      files = Lang.files(const plat.IoFs(), '../data', Directory.systemTemp.createTempSync('rehlsw-texts').path);
    });
    tearDown(() => Lang.use('English', const {}));

    final now = DateTime(2026, 12, 8, 12);
    final built = <String>[
      counted(1, 'server'),
      '${counted(1, 'server')} in ${counted(1, 'game')}',
      '${counted(12, 'server')} in ${counted(1, 'game')}',
      sinceText(now.subtract(const Duration(minutes: 1)), now),
      sinceText(now.subtract(const Duration(hours: 1)), now),
      sinceText(now.subtract(const Duration(hours: 3)), now),
      '${counted(1, 'installed game')} found.',
      counted(1, 'player'),
      counted(7, 'player'),
      counted(1, 'cvar'),
      '${counted(1, 'server')} imported',
      '"LAN party" created with ${counted(1, 'server')}.',
      'Asking ${counted(1, 'server')}',
      'Asking ${counted(40, 'server')}',
      'Testing ${counted(1, 'master server')} (Quake 3, UDP)...',
      'Testing ${counted(3, 'master server')} (Quake 3, UDP)...',
      '2 of ${counted(3, 'master server')} answered.',
      '1 of ${counted(1, 'master server')} answered.',
      // the head of the Players panel of the Preview band
      '12 + ${counted(1, 'bot')}',
      '12 + ${counted(2, 'bot')}',
      '12 + ${counted(2, 'bot')}, 3 more connecting',
      '12 + ${counted(2, 'bot')}   Red 3 : 4 Blue',
      '12 + ${counted(1, 'bot')}, 3 more connecting',
    ];

    test('the English texts', () {
      expect(built.take(6), <String>['1 server', '1 server in 1 game', '12 servers in 1 game', '1 minute ago', '1 hour ago', '3 hours ago']);
      expect(counted(0, 'server'), '0 servers');
      expect(countText(shown: 1, lastUpdated: 'T'), '1 server   Last updated: T');
      expect(countTextVector(tab: 'Lists', entries: 1, games: 1, at: 'T').$1, '1 server in 1 game   Last updated: T');
    });

    for (final lang in plat.Languages.builtIn) {
      test('$lang has an entry for each (13 S61a)', () {
        Lang.load(files, lang);
        // "1 server" and "1 cvar" read the same in Italian, "12 + 2 bots" in Spanish: there the entry
        // itself (exact or by placeholders) is the proof
        final entries = files.entries(lang);
        final byPlaceholders = plat.Placeholders(entries);
        final plain = <String>[
          for (final s in built)
            if (tr(s) == s && !entries.containsKey(s) && byPlaceholders.translate(s) == null) s,
        ];
        expect(plain, isEmpty, reason: 'left in English');
      });
    }
  });
}
