// The real fonts for layout checks (overflow, cut buttons); the test font draws every letter as a square.
import 'dart:io';

import 'package:flutter/services.dart';

/// The fonts the program draws with: its own (pubspec) and the Windows fonts of the vector skins; without them the test
/// font (one square per letter) makes every text far wider than on screen.
Future<void> loadRealFonts() async {
  final lines = File('pubspec.yaml').readAsLinesSync();
  String? family;
  final assets = <String, List<String>>{};
  for (final l in lines) {
    final f = RegExp(r'^\s*- family:\s*(.+)$').firstMatch(l);
    final a = RegExp(r'^\s*- asset:\s*(fonts/.+)$').firstMatch(l);
    if (f != null) {
      family = f.group(1)!.trim();
    } else if (a != null && family != null) {
      assets.putIfAbsent(family, () => <String>[]).add(a.group(1)!.trim());
    }
  }
  final win = '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts';
  const fallback = <String>['fonts/roboto-regular.ttf', 'fonts/roboto-bold.ttf'];
  for (final (fam, files) in const <(String, List<String>)>[
    ('Lucida Sans Unicode', <String>['l_10646.ttf']),
    ('Segoe UI', <String>['segoeui.ttf', 'segoeuib.ttf']),
    ('Tahoma', <String>['tahoma.ttf', 'tahomabd.ttf']),
    ('Lucida Console', <String>['lucon.ttf']),
  ]) {
    final existing = <String>[for (final f in files) if (File('$win/$f').existsSync()) '$win/$f'];
    assets[fam] = existing.isNotEmpty ? existing : fallback;
  }
  for (final e in assets.entries) {
    final loader = FontLoader(e.key);
    var added = false;
    for (final p in e.value) {
      final f = File(p);
      if (f.existsSync()) {
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())));
        added = true;
      }
    }
    if (added) {
      await loader.load();
    }
  }
}
