/// The golden runner: loads the cases of an area from tests/golden/<area>/*/case.json and runs each through the adapter of its area.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One golden case: its folder and its JSON.
class GoldenCase {
  GoldenCase(this.dir, this.json);
  final Directory dir;
  final Map<String, Object?> json;
  String get id => json['id'] as String;
  String get source => json['source'] as String? ?? '';
  String? get note => json['note'] as String?;
  Object? get input => json['input'];
  Object? get expected => json['expected'];
  Map<String, Object?> get inputMap => (input as Map).cast<String, Object?>();

  Uint8List file(String name) => File('${dir.path}/$name').readAsBytesSync();
  String text(String name) => File('${dir.path}/$name').readAsStringSync();
  bool has(String name) => File('${dir.path}/$name').existsSync();
}

/// An area's adapter: runs one case, returns the actual value to compare with the expected one
/// (after [expectedFor] applied the spec's fixes to oracle cases).
abstract class AreaAdapter {
  String get area;

  /// False for a case of an area that is not built yet (the test is skipped with that reason, never counted as passed).
  bool covers(GoldenCase c) => true;

  /// A reason to skip a built case here (a Windows only case on another system), null = run it.
  String? skipReason(GoldenCase c) => null;

  /// The actual result of the case (JSON form).
  Future<Object?> run(GoldenCase c);

  /// The expected value: the case's, or the corrected one where the spec fixes the old behaviour (each with a note).
  Object? expectedFor(GoldenCase c) => c.expected;
}

/// The folder of the repository: the first parent that holds tests/golden.
Directory repoRoot() {
  var d = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${d.path}/tests/golden').existsSync()) return d;
    d = d.parent;
  }
  throw StateError('tests/golden not found above ${Directory.current.path}');
}

List<GoldenCase> loadCases(String area) {
  final root = Directory('${repoRoot().path}/tests/golden/$area');
  final dirs = root.listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final d in dirs)
      if (File('${d.path}/case.json').existsSync())
        GoldenCase(d, (jsonDecode(File('${d.path}/case.json').readAsStringSync()) as Map).cast<String, Object?>()),
  ];
}

/// Deep equality of JSON values (maps without order, numbers by value); the first difference as a path, null when equal.
String? jsonDiff(Object? exp, Object? act, [String path = r'$']) {
  if (exp is num && act is num) return exp == act ? null : '$path: expected $exp, got $act';
  if (exp is Map && act is Map) {
    for (final k in exp.keys) {
      if (!act.containsKey(k)) return '$path.$k: missing (expected ${_short(exp[k])})';
      final d = jsonDiff(exp[k], act[k], '$path.$k');
      if (d != null) return d;
    }
    for (final k in act.keys) {
      if (!exp.containsKey(k)) return '$path.$k: not expected (got ${_short(act[k])})';
    }
    return null;
  }
  if (exp is List && act is List) {
    for (var i = 0; i < exp.length && i < act.length; i++) {
      final d = jsonDiff(exp[i], act[i], '$path[$i]');
      if (d != null) return d;
    }
    if (exp.length != act.length) return '$path: expected ${exp.length} items, got ${act.length}';
    return null;
  }
  if (exp == act) return null;
  return '$path: expected ${_short(exp)}, got ${_short(act)}';
}

String _short(Object? v) {
  final s = jsonEncode(v);
  return s.length > 300 ? '${s.substring(0, 300)}...' : s;
}

/// A deep copy of JSON (to change expected values safely).
Object? jsonCopy(Object? v) => jsonDecode(jsonEncode(v));

/// Bytes of a hex text.
Uint8List hex(String h) {
  final out = Uint8List(h.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}
