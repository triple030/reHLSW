import 'package:rehlsw_core/rehlsw_core.dart' show GameDef, ServerRecord;

/// One answer of Find (G53).
class FoundServer {
  const FoundServer(this.record, this.family, this.claimedBy);
  final ServerRecord record;
  final String family;

  /// A known game whose answer this is (02 rule 80), else null.
  final GameDef? claimedBy;

  String get line => 'Found: ${record.name.isEmpty ? '${record.host}:${record.port}' : record.name}, '
      '${record.map.isEmpty ? '-' : record.map}, ${record.players}/${record.max} players.';
}

/// G53: host:port or [IPv6]:port; null when it is not one.
(String, int)? parseServerAddress(String text) {
  final a = text.trim();
  final v6 = RegExp(r'^\[([0-9A-Fa-f:.]{2,45})\]:(\d{1,5})$').firstMatch(a);
  final v4 = RegExp(r'^([A-Za-z0-9](?:[A-Za-z0-9.\-]{0,251}[A-Za-z0-9])?):(\d{1,5})$').firstMatch(a);
  final m = v6 ?? v4;
  if (m == null) {
    return null;
  }
  final p = int.tryParse(m.group(2)!) ?? 0;
  return p < 1 || p > 65535 ? null : (m.group(1)!, p);
}
