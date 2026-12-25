/// The files a web build of a library reaches: conditional imports take their web branch.
library;

import 'dart:convert';
import 'dart:io';

/// What is true of `dart.library.*` on dart2js and dart2wasm.
const Set<String> _webLibraries = {'js_interop', 'js_interop_unsafe', 'js', 'html'};

const Set<String> _notOnWeb = {'dart:io', 'dart:ffi', 'dart:isolate', 'dart:cli', 'dart:mirrors'};

final RegExp _directiveRx = RegExp('^(?:import|export|part)\\s+([\'"][^;]*);', multiLine: true);
final RegExp _uriRx = RegExp('^[\'"]([^\'"]+)[\'"]');
final RegExp _branchRx = RegExp('if\\s*\\(\\s*dart\\.library\\.(\\w+)[^)]*\\)\\s*[\'"]([^\'"]+)[\'"]');

/// 64 bit types and shifts by 32 or more.
final RegExp _hazardRx = RegExp(r'\bU?[Ii]nt64List\b|\b[gs]etU?[Ii]nt64\b|(?:<<|>>>?)=?\s*(?:3[2-9]|[4-6]\d)\b');
final RegExp _literalRx = RegExp(r'(?<![\w.])(0x[0-9a-fA-F]+|\d{16,})(?![\w.])');
final RegExp _commentRx = RegExp(r'(^|\s)//.*$');

/// The largest whole number a JS number holds exactly (2^53 - 1).
final BigInt _maxSafe = BigInt.parse('9007199254740991');

class WebGraph {
  WebGraph._(this.files, this.forbidden);

  /// The files reached, absolute.
  final Set<String> files;

  /// `file: dart:io` lines.
  final List<String> forbidden;

  /// Walks from [entry]; run from the root of a package that has its `.dart_tool/package_config.json`.
  static WebGraph walk(String entry) {
    final config = File('.dart_tool/package_config.json').absolute;
    final roots = <String, Uri>{};
    final json = jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
    for (final p in (json['packages']! as List<Object?>).cast<Map<String, Object?>>()) {
      final root = '${p['rootUri']}';
      roots['${p['name']}'] = config.uri.resolve(root.endsWith('/') ? root : '$root/').resolve('${p['packageUri'] ?? 'lib/'}');
    }
    final files = <String>{}, forbidden = <String>[];
    final todo = <Uri>[File(entry).absolute.uri];
    while (todo.isNotEmpty) {
      final at = todo.removeLast();
      if (!files.add(at.toFilePath())) continue;
      for (final m in _directiveRx.allMatches(File.fromUri(at).readAsStringSync())) {
        final text = m.group(1)!;
        var uri = _uriRx.firstMatch(text)!.group(1)!;
        for (final b in _branchRx.allMatches(text)) {
          if (!_webLibraries.contains(b.group(1))) continue;
          uri = b.group(2)!;
          break;
        }
        if (uri.startsWith('dart:')) {
          if (_notOnWeb.contains(uri)) forbidden.add('${at.toFilePath()}: $uri');
        } else if (uri.startsWith('package:')) {
          final rest = uri.substring(8), slash = rest.indexOf('/');
          todo.add(roots[rest.substring(0, slash)]!.resolve(rest.substring(slash + 1)));
        } else {
          todo.add(at.resolve(uri));
        }
      }
    }
    return WebGraph._(files, forbidden);
  }

  /// `file:line: code` of every 64 bit hazard in the files of our own packages.
  List<String> hazards() {
    final out = <String>[];
    for (final f in files.where((f) => RegExp(r'rehlsw_(core|platform)[\\/]lib').hasMatch(f))) {
      final lines = File(f).readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].replaceFirst(_commentRx, '');
        final big = _literalRx.allMatches(code).any((m) => BigInt.parse(m.group(1)!) > _maxSafe);
        if (big || _hazardRx.hasMatch(code)) out.add('$f:${i + 1}: ${code.trim()}');
      }
    }
    return out;
  }
}
