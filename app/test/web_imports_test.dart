import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Libraries a browser does not have.
const Set<String> _banned = <String>{'dart:io', 'dart:ffi', 'dart:isolate', 'dart:mirrors'};

final RegExp _directive = RegExp(r'''^(?:import|export|part)\s+(?!of\b)[^;]*;''', multiLine: true);
final RegExp _uri = RegExp(r'''^(?:import|export|part)\s+['"]([^'"]+)['"]''');
final RegExp _choice = RegExp(r'''if\s*\(\s*([a-z._]+)[^)]*\)\s*['"]([^'"]+)['"]''');

/// The file a web build takes: the first condition that holds in a browser, else the default.
String _webUri(String directive) {
  for (final m in _choice.allMatches(directive)) {
    if (const <String>{'dart.library.js_interop', 'dart.library.js_interop_unsafe', 'dart.library.html'}.contains(m[1])) {
      return m[2]!;
    }
  }
  return _uri.firstMatch(directive)![1]!;
}

void main() {
  test('the web version reaches no library a browser does not have', () {
    final config = File('.dart_tool/package_config.json').absolute;
    final roots = <String, Uri>{
      for (final p in (jsonDecode(config.readAsStringSync()) as Map)['packages'] as List)
        (p as Map)['name'] as String: config.uri.resolve('${p['rootUri']}/').resolve(p['packageUri'] as String? ?? 'lib/'),
    };
    final start = File('lib/main_web.dart').absolute.uri;
    final from = <Uri, Uri?>{start: null};
    final open = Queue<Uri>()..add(start);
    final bad = <String>[];
    while (open.isNotEmpty) {
      final at = open.removeFirst();
      final file = File.fromUri(at);
      if (!file.existsSync()) {
        bad.add('missing: $at');
        continue;
      }
      for (final d in _directive.allMatches(file.readAsStringSync().replaceAll('\r', ''))) {
        final uri = Uri.parse(_webUri(d[0]!));
        if (uri.scheme == 'dart') {
          if (_banned.contains('$uri')) {
            final chain = <String>[];
            for (Uri? u = at; u != null; u = from[u]) {
              chain.add(u.pathSegments.skip(u.pathSegments.length - 3).join('/'));
            }
            bad.add('$uri <- ${chain.join(' <- ')}');
          }
          continue;
        }
        final package = uri.scheme == 'package' ? uri.pathSegments.first : '';
        // the SDK looks after its own
        if (package == 'flutter' || package == 'sky_engine') {
          continue;
        }
        final to = package.isEmpty ? at.resolveUri(uri) : roots[package]!.resolve(uri.pathSegments.skip(1).join('/'));
        if (!from.containsKey(to)) {
          from[to] = at;
          open.add(to);
        }
      }
    }
    expect(from.length, greaterThan(100), reason: 'the walk found the program');
    expect(bad, isEmpty, reason: bad.join('\n'));
  });
}
