import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show FileProblem;

import '../../theme/theme.dart';

import 'dialog_frame.dart';

/// The Servers window shows the problems of a reload here (01 rule 11c); null in tests and check runs.
void Function(List<FileProblem> problems)? gameFileProblemsHook;

/// The lines of the log: every problem of the load, one each.
List<(String, DText)> gameFileProblemLines(List<FileProblem> problems) => [for (final p in problems.take(500)) ('$p', DText.sec)];

/// Where the first problem is, as the old window said it, with the character (11b).
String gameFileProblemWhere(FileProblem p) => p.line > 0
    ? 'line ${p.line}, character ${p.col}${p.offender.isNotEmpty ? '  -  ${p.offender}' : ''}'
    : 'somewhere in the file (this kind of problem has no line)';

/// The marked line of 11b: the text before the character, the character (a TAB as an arrow, the end of the line as a
/// blank) and the rest; a long line starts 60 characters before the mark. Null when the problem has no line.
(String, String, String)? gameFileProblemMark(FileProblem p) {
  if (p.line <= 0 || p.source.isEmpty && p.offender != 'end of line') {
    return null;
  }
  final s = p.source.replaceAll('\t', '→');
  final i = (p.col - 1 - p.sourceFrom).clamp(0, s.length);
  final from = i > 80 ? i - 60 : 0;
  final mark = i < s.length ? s.substring(i, i + 1) : ' ';
  return (s.substring(from, i), mark, i < s.length ? s.substring(i + 1) : '');
}

/// "N more problems, see the log below." ('' for one problem).
String gameFileProblemMore(int n) => n <= 1 ? '' : n == 2 ? '1 more problem, see the log below.' : '${n - 1} more problems, see the log below.';

/// 01 rule 11: "Game files" dialog after a load
/// with problems: "Something went wrong.", the file, where, the problem, the log of every problem, Open folder, Close.
/// The program keeps working with everything that was read correctly.
Future<void> showGameFileProblems(BuildContext context, List<FileProblem> problems, {VoidCallback? openFolder}) {
  final first = problems.first;
  return showWindowDialog<void>(
    context,
    name: 'game-files',
    width: 660,
    height: 460,
    title: 'Game files',
    body: (ctx, close) {
      final p = Place(ctx);
      final mark = gameFileProblemMark(first);
      final more = gameFileProblemMore(problems.length);
      // the old coordinates count from a 20 px title bar; under the taller bar of the other looks the parts stand 13 px
      // lower, so the heading keeps a gap to the bar as in every other dialog (13 S100h)
      final y = p.look == null ? 13.0 : 0.0;
      return Stack(
        children: <Widget>[
          p.text(20, 34 + y, 'Something went wrong.', kind: DText.gold, key: const ValueKey<String>('game-files:head')),
          p.text(20, 62 + y, 'File:', kind: DText.dim),
          p.text(90, 62 + y, first.file.isEmpty ? '(ships with reHLSW)' : first.file, w: 550, key: const ValueKey<String>('game-files:file')),
          p.text(20, 82 + y, 'Where:', kind: DText.dim),
          p.text(90, 82 + y, gameFileProblemWhere(first), w: 550),
          p.text(20, 102 + y, 'Problem:', kind: DText.dim, key: const ValueKey<String>('game-files:problem-label')),
          p.text(90, 102 + y, first.detail, kind: DText.red, w: 550, key: const ValueKey<String>('game-files:problem')),
          // the code line under the Problem row, with Place.at keeping no look shift of its own (Place.dy)
          if (mark != null) p.at(20, 114 + y + p.dy, _MarkedLine(mark), width: 620, height: 22),
          if (more.isNotEmpty) p.text(20, 150 + y, more, kind: DText.dim, key: const ValueKey<String>('game-files:more')),
          p.text(20, 180 + y, 'Log:', kind: DText.dim),
          p.box(20, 190 + y, 640, 400, gameFileProblemLines(problems), key: const ValueKey<String>('game-files:log')),
          if (openFolder != null) p.button(20, 120, 430, 'Open folder', onTap: openFolder),
          p.button(560, 640, 430, 'Close', primary: true, onTap: close),
        ],
      );
    },
  );
}

/// The character on the red box: white or black, the one that reads better (01 rule 11d; 4.5:1 where one of them can).
Color _onRed(Color red) {
  double lum(Color c) {
    double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
  }
  final l = lum(red);
  return (1.05 / (l + 0.05)) >= ((l + 0.05) / 0.05) ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
}

/// The line of the problem on a dark band, the character in a red box (old `GameFileProblemWindow.Detail`).
class _MarkedLine extends StatelessWidget {
  const _MarkedLine(this.mark);
  final (String, String, String) mark;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final m = RehlswTheme.metricsOf(context);
    final base = t.body.copyWith(color: c.textSecondary);
    return Container(
      key: const ValueKey<String>('game-files:mark'),
      color: c.list,
      padding: EdgeInsets.only(left: m.px(8)),
      alignment: Alignment.centerLeft,
      child: PText.rich(
        TextSpan(
          style: base,
          children: <InlineSpan>[
            TextSpan(text: mark.$1),
            TextSpan(text: mark.$2, style: base.copyWith(color: _onRed(c.danger), background: Paint()..color = c.danger)),
            TextSpan(text: mark.$3),
          ],
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
      ),
    );
  }
}
