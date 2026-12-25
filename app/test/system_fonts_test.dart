import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';

class _FakeProcess implements Process {
  _FakeProcess({
    required this.stdout,
    Stream<List<int>>? stderr,
    required this.exitCode,
  }) : stderr = stderr ?? const Stream<List<int>>.empty();

  final List<ProcessSignal> signals = <ProcessSignal>[];

  @override
  final Stream<List<int>> stdout;

  @override
  final Stream<List<int>> stderr;

  @override
  final Future<int> exitCode;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    return true;
  }

  @override
  int get pid => 12345;

  @override
  IOSink get stdin => throw UnimplementedError();
}

void main() {
  test('font names are cleaned: sorted, no duplicates, no vertical or odd names, bounded', () {
    final raw = <String>[
      'Consolas',
      '@MS Gothic',
      'arial',
      'Arial',
      '',
      '  Tahoma  ',
      'Bad\u0007Name',
      'x' * 65,
      for (var i = 0; i < 3000; i++) 'Font $i',
    ];
    final out = DesktopPlatform.cleanFontNames(raw);
    expect(out.length, 2000);
    expect(out, contains('Consolas'));
    expect(out, contains('Tahoma'));
    expect(out.where((f) => f.toLowerCase() == 'arial').length, 1);
    expect(out.any((f) => f.startsWith('@') || f.contains('\u0007') || f.length > 64 || f.isEmpty), isFalse);
    final sorted = [...out]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    expect(out, sorted);
  });

  test('LinuxDesktopPlatform.queryFcListFonts parses output and sends SIGKILL on timeout', () async {
    final okProc = _FakeProcess(
      stdout: Stream<List<int>>.value(utf8.encode('DejaVu Sans,DejaVu Sans Condensed\nLiberation Mono\n')),
      exitCode: Future<int>.value(0),
    );
    final okFonts = await LinuxDesktopPlatform.queryFcListFonts(
      startProcess: (_, _) async => okProc,
    );
    expect(okFonts, <String>['DejaVu Sans', 'DejaVu Sans Condensed', 'Liberation Mono']);
    expect(okProc.signals, isEmpty);

    final hungExit = Completer<int>();
    final hungOut = StreamController<List<int>>();
    final hungProc = _FakeProcess(
      stdout: hungOut.stream,
      exitCode: hungExit.future,
    );
    final timedOut = await LinuxDesktopPlatform.queryFcListFonts(
      startProcess: (_, _) async => hungProc,
      timeout: const Duration(milliseconds: 20),
    );
    expect(timedOut, isEmpty);
    expect(hungProc.signals, contains(ProcessSignal.sigkill));
    await hungOut.close();
  });

  test('this Windows machine lists its installed fonts', () async {
    final fonts = DesktopPlatform.cleanFontNames(await const WinDesktopPlatform().fontFamilies());
    expect(fonts.length, greaterThan(20));
    for (final f in <String>['Arial', 'Consolas', 'Courier New', 'Lucida Console', 'Tahoma']) {
      expect(fonts, contains(f));
    }
  }, skip: !Platform.isWindows);
}
