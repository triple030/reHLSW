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
  final win = '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts';
  for (final (fam, files) in <(String, List<String>)>[
    ('Lucida Sans Unicode', ['l_10646.ttf']),
    ('Segoe UI', ['segoeui.ttf', 'segoeuib.ttf']),
    ('Tahoma', ['tahoma.ttf', 'tahomabd.ttf']),
    ('Lucida Console', ['lucon.ttf']),
  ]) {
    assets[fam] = [for (final f in files) '$win\\$f'];
  }
  for (final e in assets.entries) {
    final loader = FontLoader(e.key);
    for (final p in e.value) {
      if (File(p).existsSync()) {
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(File(p).readAsBytesSync())));
      }
    }
    await loader.load();
  }
}
