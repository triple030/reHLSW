// 06 S0b, design rules T2: the band under the list is `Preview` in every skin and theme; the window with one server's
// details is `Server info` (title `Server info - NAME`, the entries that open it `Server info...`, the Retro tool and
// tip `Server info`) and `Server info` names nothing else; no text of the program says "Game Info". Three looks at it:
// what every Servers window asks to show (bands open and folded, every menu of its bar, the row menu, tool tips, the
// Server info window), the language files, and every text literal of the app's code.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/ui/servers/info_window.dart' show infoTitle;
import 'package:rehlsw/ui/widgets/menus.dart';

import 'servers_game_menu_test.dart' show q3Library;
import 'servers_menus_test.dart' show menuRows;
import 'skins_support.dart';

/// "Game Info" in any case and spelling (Game info, game-info, GameInfo).
final RegExp _gameInfo = RegExp(r'game[ _-]?info', caseSensitive: false);
final RegExp _serverInfo = RegExp('server info', caseSensitive: false);

/// The only texts that may say "server info": the window's name, the entries that open it, its title.
bool _windowName(String s) => s == 'Server info' || s == 'Server info...' || s.startsWith('Server info - ');

/// What [s] says wrong: "Game Info" anywhere, or "server info" other than as the window's name.
bool _bad(String s) => _gameInfo.hasMatch(s) || (_serverInfo.hasMatch(s) && !_windowName(s));

Finder _key(String k) => find.byKey(ValueKey<String>(k));

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// The words of the menu bar of [skin] (none in reHLSW and 2003).
List<String> _bar(String skin) => isRetro(skin) ? const <String>['reHLSW', 'Server list', 'Server', 'Games', 'View'] : const <String>[];

/// The entries of the open menus, one text each (marks of off, checked and submenu entries left out).
List<String> _entries() => <String>[
  for (final l in MenuShots.text.split('\n'))
    for (var e in l.split('\t').last.split(' | '))
      if (e != '-' && e.isNotEmpty) e.replaceFirst(RegExp(r'^~'), '').replaceFirst(RegExp(r'^\[[ x]\] '), '').replaceFirst(RegExp(r' >$'), ''),
];

void main() {
  test('06 S0b the window title is Server info - NAME', () {
    expect(_bad('Game Info - x'), isTrue);
    expect(_bad('Server info - x'), isFalse);
    expect(_bad('Toggle Server info'), isTrue);
  });

  for (final skin in everySkin) {
    testWidgets('06 S0b $skin: the band says Preview, the window and what opens it Server info, nothing Game Info', (t) async {
      final asked = Lang.debugAsked = <String>[];
      addTearDown(() => Lang.debugAsked = null);
      MenuShots.on = true;
      addTearDown(() => MenuShots.on = false);
      final shown = <String>[];
      final (m, ui, _) = await pumpSkin(t, skin, library: q3Library(), size: const Size(1400, 1000));
      for (final on in const <bool>[true, false]) {
        ui.setInfo(on);
        await _frames(t);
      }
      for (final w in _bar(skin)) {
        await t.tap(_key(isRetro(skin) ? 'win-menu:$w' : 'classic-menu:$w'));
        await _frames(t);
        expect(MenuShots.text, isNotEmpty, reason: w);
        shown.addAll(_entries());
        if (isRetro(skin) && w == 'Server') {
          expect(_entries(), contains('Server info...'), reason: 'the Server menu opens the window by its name (13 S100n)');
        }
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _frames(t);
      }
      final row = m.view.first;
      final g = await t.startGesture(t.getCenter(_key('row:${row.key}')), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await g.up();
      await _frames(t);
      final rowMenu = _entries();
      shown.addAll(rowMenu);
      // the row menu opens the window by its name (05 L36c)
      expect(rowMenu, contains('Server info...'));
      final open = <String>[
        for (final e in MenuShots.text.split('\n'))
          for (final x in e.split('\t').last.split(' | '))
            if (x != '-' && !x.startsWith('~')) x,
      ];
      await t.tapAt(t.getCenter(find.byWidget(menuRows()[open.indexOf('Server info...')].widget)));
      await _frames(t);
      expect(_key('info-field:Map'), findsOneWidget, reason: 'Server info... opens the window');
      if (isRetro(skin)) {
        expect(asked, contains('Server info'), reason: 'the Retro tool and its tip (13 S100j)');
      }
      final bad = <String>[
        for (final s in <String>[...asked, ...shown])
          if (_bad(s)) s,
      ];
      expect(bad, isEmpty);
      if (!isClassic(skin)) {
        expect(<String>[...asked, ...shown].any((s) => s.contains('Preview')), isTrue, reason: 'the band is named');
      }
      expect(infoTitle(row), startsWith('Server info - '));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }

  test('06 S0b the language files: Preview, Server info only as the window, never Game Info', () {
    for (final f in Directory('../data/lang').listSync().whereType<File>().where((f) => f.path.endsWith('.txt'))) {
      final lines = <String>[
        for (final l in f.readAsLinesSync())
          if (l.contains(' =>')) l,
      ];
      final keys = <String>[for (final l in lines) l.substring(0, l.indexOf(' =>'))];
      expect(keys.where(_bad), isEmpty, reason: f.path);
      expect(lines.where(_gameInfo.hasMatch), isEmpty, reason: f.path);
      for (final k in const <String>['Preview', 'Toggle Preview', 'Server info', 'Server info...', 'Server info - {server}']) {
        expect(keys, contains(k), reason: '${f.path} $k');
      }
    }
  });

  test('06 S0b no text literal of the app says Game Info or server info but as the window', () {
    final hits = <String>[];
    final literal = RegExp(r"'([^'\\]|\\.)*'");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final (i, l) in f.readAsLinesSync().indexed) {
        final code = l.trimLeft().startsWith('//') ? '' : l;
        for (final mm in literal.allMatches(code)) {
          final s = mm.group(0)!;
          if (_bad(s.substring(1, s.length - 1))) {
            hits.add('${f.path}:${i + 1}: $s');
          }
        }
      }
    }
    expect(hits, isEmpty);
  });
}
