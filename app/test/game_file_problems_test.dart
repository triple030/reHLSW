// 01 rule 11 (old app GameFileProblemWindow): a broken user game file is shown, not skipped silently.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/game_file_problems.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show host;

void main() {
  test('a broken games_user.yml gives problems with file, line and text', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-gf');
    File('${dir.path}/games_user.yml').writeAsStringSync('games:\n  mygame:\n    title: My game\n    query:\n      family: nosuchfamily\n   bad indent: [\n');
    final c = Catalog.build(DirCatalogFiles('../data', userDir: dir.path));
    expect(c.problems, isNotEmpty);
    expect(c.problems.first.file, contains('games_user.yml'));
    final lines = gameFileProblemLines(c.problems);
    expect(lines.length, c.problems.length);
  });

  testWidgets('Game files window: the first problem and the log of all; Close', (t) async {
    final ctx = await host(t);
    const ps = [FileProblem('usergames/a.yml', 3, 7, 'Unknown family "x".'), FileProblem('usergames/b.yml', 0, 0, 'Not a games file.')];
    unawaited(showGameFileProblems(ctx, ps));
    await t.pumpAndSettle();
    expect(find.text('Game files'), findsOneWidget);
    expect(find.text('Something went wrong.'), findsOneWidget);
    expect(find.text('usergames/a.yml'), findsOneWidget);
    expect(find.text('line 3, character 7'), findsOneWidget);
    expect(find.text('Unknown family "x".'), findsOneWidget);
    expect(find.text('usergames/b.yml: Not a games file.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Close')));
    await t.pumpAndSettle();
    expect(find.text('Something went wrong.'), findsNothing);
  });

  test('11b: where names the character; the mark splits the line at it; the rest is counted', () {
    final problems = <FileProblem>[];
    readGameText('usergames/a.yml', 'games:\n  mine:\n    title: Mine\n    quer: 1\n', [], problems, FileReadState(), {});
    final p = problems.first;
    expect(gameFileProblemWhere(p), 'line 4, character 5  -  "q"');
    expect(gameFileProblemMark(p), ('    ', 'q', 'uer: 1'));
    const tab = FileProblem('f', 3, 1, 'A TAB is not allowed', '\tname: x');
    expect(gameFileProblemMark(tab)!.$2, '\u2192');
    expect(gameFileProblemMark(const FileProblem('f', 0, 0, 'x')), isNull);
    expect(gameFileProblemMore(1), '');
    expect(gameFileProblemMore(2), '1 more problem, see the log below.');
    expect(gameFileProblemMore(5), '4 more problems, see the log below.');
  });

  testWidgets('11b: the window shows the marked line and the count', (t) async {
    final ctx = await host(t);
    const ps = [FileProblem('usergames/a.yml', 4, 5, 'Unknown field', '    quer: 1'), FileProblem('usergames/b.yml', 0, 0, 'x')];
    unawaited(showGameFileProblems(ctx, ps));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('game-files:mark')), findsOneWidget);
    expect(find.text('1 more problem, see the log below.'), findsOneWidget);
    expect(find.text('line 4, character 5  -  "q"'), findsOneWidget);
  });
}
