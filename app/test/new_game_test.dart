// 08 GD3a (old app CustomGames.Families, NewGameWindow): New game with GameSpy v1, GameSpy v3 and an own query template.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/new_game.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show host;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

int famOf(String f) => newGameFamilies.indexWhere((x) => x.$2 == f);

void main() {
  test('the protocols of the old dialog, in its order', () {
    expect([for (final f in newGameFamilies) f.$2], ['goldsrc', 'q3', 'q2', 'qw', 'd3', 'gs1', 'gs3', 'tpl']);
    expect(newGameFamilies[famOf('gs1')].$1, r'GameSpy v1 (\info\)');
    expect(masterTypes('gs3'), ['GameSpy master servers (host)']);
    expect(extraLabel('gs1', 0), 'GameSpy game name:');
  });

  test('GameSpy v1 and v3: game name and key checked, written as a gamespy block', () {
    for (final f in ['gs1', 'gs3']) {
      final (bad, why) = newGameDef(catalog, name: 'My GS Game', family: famOf(f), masterType: 0, masters: '', extra: 'Bad Name', extra2: 'abc123', ports: '7777', join: '<ADDRPORT>');
      expect(bad, isNull);
      expect(why, contains('GameSpy game name'));
      final (g, err) = newGameDef(catalog, name: 'My GS Game', family: famOf(f), masterType: 0, masters: '', extra: 'mygame', extra2: 'AbC123', ports: '7777', join: '<ADDRPORT>');
      expect(err, isNull);
      expect(g!.family, f);
      expect(g.onlineSource, 'gs1:mygame:AbC123');
      expect(upsertGameText('', g).text, contains('gamespy:\n        mygame: AbC123'));
      final (_, k) = newGameDef(catalog, name: 'My GS Game', family: famOf(f), masterType: 0, masters: '', extra: 'mygame', extra2: 'short', ports: '7777', join: '<ADDRPORT>');
      expect(k, contains('6 letters or digits'));
    }
  });

  test('own query template: the example is a valid template, missing file asked for, the game takes it', () {
    final (t, err) = tplFromText(queryTemplateExample);
    expect(err, isNull, reason: 'the example of the old app');
    expect(tplValidate(t), isNull);
    final fs = plat.MemFs();
    expect(readQueryTemplate(fs, '/user').$2, "Press 'Open template file' first.");
    expect(writeQueryTemplateOnce(fs, '/user'), '/user/templates');
    expect(utf8.decode(fs.read('/user/templates/query-template.txt')!), queryTemplateExample);
    fs.write('/user/templates/query-template.txt', utf8.encode('transport = udp\nrequest = x\nformat = kv\nname = n\n'));
    writeQueryTemplateOnce(fs, '/user');
    expect(utf8.decode(fs.read('/user/templates/query-template.txt')!), startsWith('transport = udp\nrequest = x'), reason: 'kept');
    final (tpl, _) = readQueryTemplate(fs, '/user');
    final (g, why) = newGameDef(catalog, name: 'Tpl Game', family: famOf('tpl'), masterType: 0, masters: '', extra: '', ports: '27960', join: '+connect <ADDRPORT>', template: tpl);
    expect(why, isNull);
    expect(g!.family, 'tpl');
    expect(g.query, isNotNull);
    final (none, need) = newGameDef(catalog, name: 'Tpl Game', family: famOf('tpl'), masterType: 0, masters: '', extra: '', ports: '27960', join: '+connect <ADDRPORT>');
    expect(none, isNull);
    expect(need, "Press 'Open template file' first.");
  });

  test('template test lines (old app texts)', () {
    final (t, _) = tplFromText(queryTemplateExample);
    expect(templateTestLines(t!, null, 0, '198.51.100.1:27960'), ['[NONE] no answer (check transport, request and port-offset).']);
    expect(templateTestLines(t, utf8.encode('garbage'), 12, '198.51.100.1:27960').last, startsWith('[NO MATCH]'));
    final answer = [0xFF, 0xFF, 0xFF, 0xFF, ...utf8.encode('statusResponse\n\\sv_hostname\\My Server\\mapname\\q3dm17\\sv_maxclients\\16\\clients\\3\n')];
    expect(templateTestLines(t, answer, 30, '198.51.100.1:27960').last, startsWith('[OK] name: My Server | map: q3dm17 | players: 3/16'));
    expect(parseTestAddress('198.51.100.1:27960'), ('198.51.100.1', 27960));
    expect(parseTestAddress('nohost'), isNull);
  });

  testWidgets('the dialog: GameSpy fields and the template part follow the protocol', (t) async {
    final ctx = await host(t);
    final fs = plat.MemFs();
    final opened = <String>[];
    unawaited(showNewGame(ctx, catalog, add: (_) => null, fs: fs, dataDir: '/user', openFolder: opened.add));
    await t.pumpAndSettle();
    await t.tap(key('new-game:protocol'));
    await t.pumpAndSettle();
    await t.tap(find.text('GameSpy v3 / QR2').last);
    await t.pumpAndSettle();
    expect(key('new-game:extra'), findsOneWidget);
    expect(key('new-game:extra2'), findsOneWidget);
    expect(key('new-game:masters'), findsNothing);
    await t.tap(key('new-game:protocol'));
    await t.pumpAndSettle();
    await t.tap(find.text('Other game (own query template)').last);
    await t.pumpAndSettle();
    expect(key('new-game:tpl-open'), findsOneWidget);
    expect(key('new-game:tpl-addr'), findsOneWidget);
    expect(key('new-game:type'), findsNothing);
    await t.tap(key('new-game:tpl-open'));
    await t.pumpAndSettle();
    expect(opened, ['/user/templates']);
    expect(fs.read('/user/templates/query-template.txt'), isNotNull);
    await t.enterText(find.byKey(const ValueKey<String>('new-game:tpl-addr')), 'nohost');
    await t.tap(key('new-game:tpl-test'));
    await t.pumpAndSettle();
    expect(find.text('Enter the server as ip:port (the game port).'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey<String>('new-game:tpl-addr')), '198.51.100.1:27960');
    await t.tap(key('new-game:tpl-test'));
    await t.pumpAndSettle();
    expect(find.text('[NONE] no answer (check transport, request and port-offset).'), findsOneWidget);
  });
}
