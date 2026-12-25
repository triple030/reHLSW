/// Master list entries of the user's slots (games_user.yml masters:), checked strictly (03-masters user-masters).
library;

final RegExp _entryRx = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.\-]{0,98}(/\d{1,5}(\+\d{1,5})?(/[A-Za-z0-9_\-:.]{0,40})?)?$');
final RegExp _colonRx = RegExp(r'^([A-Za-z0-9][A-Za-z0-9.\-]{0,98}):(\d{1,5}(?:\+\d{1,5})?)(/[A-Za-z0-9_\-:.]{0,40})?$');
const int maxMasterEntries = 20;

/// host:port[/arg] to the internal host/port[/arg]; anything else as it is.
String masterSlash(String x) {
  final m = _colonRx.firstMatch(x);
  return m == null ? x : '${m.group(1)}/${m.group(2)}${m.group(3) ?? ''}';
}

bool _portsOk(String entry) {
  final p = entry.split('/');
  if (p.length < 2) return true;
  for (final x in p[1].split('+')) {
    final n = int.tryParse(x);
    if (n != null && (n < 1 || n > 65535)) return false;
  }
  return true;
}

/// Valid entries only, in the internal form, without duplicates (case blind), at most 20.
List<String> cleanMasterEntries(Iterable<String> items) {
  final out = <String>[];
  final seen = <String>{};
  for (final raw in items) {
    final x = masterSlash(raw.trim());
    if (x.contains('\n') || !_entryRx.hasMatch(x) || !_portsOk(x)) continue;
    if (!seen.add(x.toLowerCase())) continue;
    out.add(x);
    if (out.length >= maxMasterEntries) break;
  }
  return out;
}

/// An internal entry as it is shown and written: host, host:port, host:port/arg.
String masterShow(String entry) {
  final i = entry.indexOf('/');
  if (i < 0) return entry;
  final j = entry.indexOf('/', i + 1);
  if (j < 0) return '${entry.substring(0, i)}:${entry.substring(i + 1)}';
  return '${entry.substring(0, i)}:${entry.substring(i + 1, j)}/${entry.substring(j + 1)}';
}
