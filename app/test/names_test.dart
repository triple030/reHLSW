// Brand and trademark consistency check: ensures standalone "hlsw" never appears outside the project name reHLSW.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// "hlsw" not preceded by "re" (any case).
final RegExp foreignName = RegExp(r'(?<![Rr][Ee])[Hh][Ll][Ss][Ww]');

/// Files permitted to contain the standalone token: this test, the legacy list import test whose fixtures
/// reflect original list file entries (docs/reference/DATA-ORIGINS.md), and the release README tribute to Timo Stripf.
const allowed = [
  'app/test/names_test.dart',
  'packages/rehlsw_core/test/old_lists_test.dart',
  'tools/app/release-README.txt',
  'tools/app/release-README-linux.txt',
];

List<String> hits(Directory root) {
  final out = <String>[];
  if (!root.existsSync()) {
    return out;
  }
  for (final f in root.listSync(recursive: true).whereType<File>()) {
    final p = f.path.replaceAll(r'\', '/');
    if (!RegExp(r'\.(dart|ya?ml|json|txt|md|py|cpp|h|rc|cmake|ps1|cs|sql|sh|iss|tsv)$|/(Caddyfile[^/]*|Dockerfile)$').hasMatch(p) ||
        RegExp(r'/(\.dart_tool|build|obj|bin/Debug|bin/Release|__pycache__)/').hasMatch(p) ||
        allowed.any(f.absolute.path.replaceAll(r'\', '/').endsWith) ||
        f.lengthSync() > 8 << 20) {
      continue;
    }
    final lines = f.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      if (foreignName.hasMatch(lines[i])) {
        out.add('$p:${i + 1}: ${lines[i].trim()}');
      }
    }
  }
  return out;
}

void main() {
  test('the pattern: hlsw and hlsw.org found, reHLSW and rehlsw_core not', () {
    expect(foreignName.hasMatch('hlsw.org'), isTrue);
    expect(foreignName.hasMatch('see HLSW here'), isTrue);
    expect(foreignName.hasMatch('reHLSW 1.0.0, rehlsw_core, ReHlsw'), isFalse);
  });

  test('brand consistency: no standalone hlsw token in app/lib, app/test, the runner, packages, data/, tools/, server/', () {
    final roots = <Directory>[
      Directory('lib'),
      Directory('test'),
      Directory('windows/runner'),
      Directory('../data'),
      Directory('../tools'),
      Directory('../server'),
      for (final d in Directory('../packages').listSync().whereType<Directory>())
        for (final sub in ['lib', 'bin', 'tool', 'test', 'sql']) Directory('${d.path}/$sub'),
    ];
    final found = [for (final r in roots) ...hits(r)];
    expect(found, isEmpty, reason: found.join('\n'));
  });
}
