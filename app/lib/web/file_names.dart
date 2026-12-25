/// Names of files that come from the user or go to them, as a browser needs them.
library;

final RegExp _notInName = RegExp(r'[\x00-\x1F\x7F\\/]');

/// Characters that turn the reading direction: with them a name can look as if it had another ending.
final RegExp _bidi = RegExp('[\u202A-\u202E\u2066-\u2069]');

/// The longest name of a picked or saved file.
const int maxFileName = 128;

/// The name of a picked or saved file as the program uses it: no folder, no control or direction character, never empty,
/// `.` or `..`, at most [maxFileName] characters with its ending kept.
String safeFileName(String raw) {
  var name = raw.replaceAll(_bidi, '').replaceAll(_notInName, '_').trim();
  if (name.length > maxFileName) {
    final dot = name.lastIndexOf('.');
    final ending = dot > 0 && name.length - dot <= 16 ? name.substring(dot) : '';
    var end = maxFileName - ending.length;
    // never half a surrogate pair
    if (name.codeUnitAt(end - 1) & 0xFC00 == 0xD800) {
      end--;
    }
    name = '${name.substring(0, end).trimRight()}$ending';
  }
  return name.isEmpty || name == '.' || name == '..' ? 'file' : name;
}

/// One folder or file name in [storedNameOk]: no control character, none Windows forbids, no blank or dot at its end.
final RegExp _storedPart = RegExp(r'^[^\x00-\x1F\x7F\\/:*?"<>|]*[^\x00-\x20\x7F\\/:*?"<>|.]$');

/// True when [name] (`settings.json`, `lang/German.txt`) can be a file below the user's folder. Any script of the site can
/// write to `localStorage`: a name that leads out of the folder is none of ours.
bool storedNameOk(String name) =>
    name.isNotEmpty && name.length <= 255 && !name.contains(_bidi) && name.split('/').every(_storedPart.hasMatch);

/// The entries of [sizes] (name and bytes, oldest first) that go so that one of [adding] bytes fits: at most [maxFiles]
/// files and [maxBytes] bytes in all.
List<String> evictedFor(Map<String, int> sizes, int adding, {required int maxFiles, required int maxBytes}) {
  final out = <String>[];
  var files = sizes.length, bytes = sizes.values.fold<int>(0, (n, x) => n + x);
  for (final e in sizes.entries) {
    if (files < maxFiles && bytes + adding <= maxBytes) {
      break;
    }
    out.add(e.key);
    files--;
    bytes -= e.value;
  }
  return out;
}

/// The type a download of the text file [name] is offered with.
String textTypeOf(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.csv')) {
    return 'text/csv;charset=utf-8';
  }
  return n.endsWith('.json') ? 'application/json' : 'text/plain;charset=utf-8';
}

final RegExp _ending = RegExp(r'^\*(\.[A-Za-z0-9]+)$');

/// The `accept` value for the first patterns of a Windows file filter (`Theme files\u0000*.yml;*.res\u0000...`): endings
/// with commas between them, '' = any file. A browser knows no wildcard within an ending: such a pattern is left out.
String acceptOf(String? filter) {
  final parts = (filter ?? '').split('\u0000');
  final first = parts.length > 1 ? parts[1].split(';') : const <String>[];
  if (first.contains('*.*')) {
    return '';
  }
  return <String>[for (final p in first) ?_ending.firstMatch(p.trim())?.group(1)].join(',');
}
