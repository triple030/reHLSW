// Design rules T1: no shown text says how reHLSW works inside (words of the code, what it "knows" or "speaks", broken
// grammar). Two looks at it: the English of the language files and every text literal of the program's code.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

/// Words of the code or of the inside of reHLSW that no shown text uses (design rules T1).
final List<RegExp> _inside = <RegExp>[
  RegExp(r'\bthis entry\b', caseSensitive: false),
  RegExp('protected store', caseSensitive: false),
  RegExp('server browser', caseSensitive: false),
  RegExp(r'\bnot built\b', caseSensitive: false),
  RegExp(r'\bis no installer\b', caseSensitive: false),
  RegExp(r'\bspeaks it\b', caseSensitive: false),
  RegExp('reHLSW knows', caseSensitive: false),
];

bool _bad(String s) => _inside.any((r) => r.hasMatch(s));

/// The English of every entry of [f] (the part before ` =>`).
List<String> _keys(File f) => <String>[
  for (final l in f.readAsLinesSync())
    if (!l.startsWith('#') && l.contains(' =>')) l.substring(0, l.indexOf(' =>')),
];

/// Every quoted text of a code line (lines that are comments left out).
final RegExp _literal = RegExp(r"'([^'\\]|\\.)*'" r'|"([^"\\]|\\.)*"');

void main() {
  test('design rules T1: the words of the inside are found', () {
    expect(_bad('Joins started from the server browser use this entry for: X'), isTrue);
    expect(_bad('Official Steam masters require a Web API key (saved in protected store).'), isTrue);
    expect(_bad('Rcon protocol BF3 is not built yet.'), isTrue);
    expect(_bad('The update is no installer.'), isTrue);
    expect(_bad('None of your Half-Life installs speaks it.'), isTrue);
    expect(_bad('This server belongs to no game reHLSW knows. Add it as a new game?'), isTrue);
    expect(_bad('Used to join Half-Life servers.'), isFalse);
    expect(_bad('Not used to join servers.'), isFalse);
  });

  test('design rules T1: no entry of the language files says how reHLSW works inside', () {
    final files = Directory('../data/lang').listSync().whereType<File>().where((f) => f.path.endsWith('.txt')).toList();
    expect(files, isNotEmpty);
    for (final f in files) {
      expect(_keys(f).where(_bad), isEmpty, reason: f.path);
    }
  });

  test('design rules T9, T10: the language files hold no text of a dropped part (chat, friends, the old Settings pages)', () {
    // the words of the chat and friends windows, the old Games tool tip and the second spelling of Colors
    const dropped = <String>['Login', 'Profile', 'Offline', 'Users', 'Leave', 'Emoji', 'Toggle Games', 'Colours', 'Text styles', 'Tile'];
    for (final f in Directory('../data/lang').listSync().whereType<File>().where((f) => f.path.endsWith('.txt'))) {
      expect(_keys(f).map((k) => k.trim()).where(dropped.contains), isEmpty, reason: f.path);
    }
  });

  test('design rules T10, 13 S61a: the Game Options lines and the new questions are translated whole', () {
    const shown = <String>[
      'Used to join Quake 3 Arena servers.',
      'Not used to join servers.',
      r'Location: C:\Games\Quake3',
      'Size on disk: 512 MB',
      'Example: +connect 192.168.1.10:27015',
      'Remove My Game? Its server list and settings are deleted. Your game files stay.',
      "This server's game is not in reHLSW yet. Add the game?",
      'Built-in feed active for Steam server lists. An own Steam Web API key is optional for direct live Valve queries.',
      'Too many shortcuts of this game on the desktop. Delete one, then try again.',
    ];
    for (final lang in plat.Languages.builtIn) {
      final entries = plat.Languages.parse(File('../data/lang/$lang.txt').readAsLinesSync());
      final ph = plat.Placeholders(entries);
      final plain = <String>[
        for (final s in shown)
          if ((entries[s] ?? ph.translate(s)) == null) s,
      ];
      expect(plain, isEmpty, reason: '$lang left in English');
    }
    // the value stays as it is, the words around it are the entry's
    final german = plat.Languages.parse(File('../data/lang/German.txt').readAsLinesSync());
    final de = plat.Placeholders(german);
    expect(de.translate(r'Location: C:\Games\Quake3'), german['Location: {path}']!.replaceAll('{path}', r'C:\Games\Quake3'));
    expect(de.translate('Used to join Quake 3 Arena servers.'), german['Used to join {game} servers.']!.replaceAll('{game}', 'Quake 3 Arena'));
    expect(german['Location: {path}'], startsWith('Speicherort: '));
  });

  test('design rules T1: no text literal of the program says how reHLSW works inside', () {
    final hits = <String>[];
    for (final dir in const <String>['lib', '../packages/rehlsw_core/lib', '../packages/rehlsw_platform/lib']) {
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        for (final (i, l) in f.readAsLinesSync().indexed) {
          final code = l.trimLeft().startsWith('//') ? '' : l;
          for (final m in _literal.allMatches(code)) {
            final s = m.group(0)!;
            if (_bad(s.substring(1, s.length - 1))) {
              hits.add('${f.path}:${i + 1}: $s');
            }
          }
        }
      }
    }
    expect(hits, isEmpty);
  });
}
