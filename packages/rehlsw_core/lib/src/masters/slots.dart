/// The slot of the Masters page per game (03-masters rule 61): id, default port, transport, built-in entries.
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../catalog/master_entries.dart';
import '../query/list_filter.dart' show splitSource;
import 'lists.dart' show effectiveSource;

class MasterSlot {
  const MasterSlot(this.id, this.defaults, [this.defaultPort = 0, this.transport = 'UDP']);
  final String id;
  final List<String> defaults;

  /// The port of an entry without one (0 = every entry names its port).
  final int defaultPort;
  final String transport;
}

/// The slot of a game; null = not configurable (Steam API key, web lists).
MasterSlot? slotFor(Catalog c, GameDef d) {
  final parts = splitSource(d.onlineSource);
  final src = parts.isEmpty ? '' : parts.first;
  final kind = src.split(':').first;
  List<String> own(int skip) => src.length > skip ? src.substring(skip).split(',') : const [];
  List<String> shared(String list) => c.masterLists[list] ?? const [];
  if (d.key.startsWith('custom:') && kind == 'gs1') return MasterSlot('game:${d.key}', shared('gamespy'), 28900, 'TCP');
  switch (kind) {
    case 'won2':
      return MasterSlot('won2', shared('won2'), 27010);
    case 'valve':
      return MasterSlot('valve', cleanMasterEntries(shared('steam')), 27011);
    case 'dpmaster':
      return MasterSlot('dpmaster', shared('dpmaster'), 27950);
    case 'gs1' || 'gsm':
      return MasterSlot('gs1', shared('gamespy'), 28900, 'TCP');
    case 'gs2':
      final w = src.length > 4 ? src.substring(4).split(':') : const <String>[];
      final defs = w.length >= 3 && w[0].isNotEmpty ? [w[0]] : shared('gamespy2');
      return MasterSlot('gs2', defs, 28910, 'TCP');
    case 'ut2k4':
      return MasterSlot('ut2k4', shared('ut2k4'), 28902, 'TCP');
    case 'qwm':
      return MasterSlot('qwm', own(4), 27000);
    case 'd3m':
      return MasterSlot('d3m', own(4), 27650);
    case 'zanm':
      return MasterSlot('zanm', own(5), 15300);
    case 'cubem':
      return MasterSlot('cubem', own(6), 28787, 'TCP');
    case 'ottd':
      return MasterSlot('ottd', own(5), 3976, 'TCP');
    case 'odamexm':
      return MasterSlot('odamexm', own(8), 15000);
    case 'q2m':
      return MasterSlot('q2m', own(4), 27900);
    case 'dp':
      return MasterSlot('game:${d.key}', own(3));
    case '' || 'steam':
      final port = switch (d.family) {
        'q3' => 0,
        'q2' => 27900,
        'qw' => 27000,
        'd3' => 27650,
        'gs1' || 'gs3' => 28900,
        'goldsrc' => 27010,
        _ => -1,
      };
      if (port < 0) return null;
      return MasterSlot('game:${d.key}', const [], port, d.family == 'gs1' || d.family == 'gs3' ? 'TCP' : 'UDP');
  }
  return null;
}

/// The slot whose entries a scan of a source part of kind [kind] asks (03 rule 61); null: the part has no slot (web
/// lists, the Steam Web API, masters of one protocol).
String? scanSlot(String kind, String gameKey) => switch (kind) {
      'won2' || 'dpmaster' || 'ut2k4' || 'valve' || 'qwm' || 'q2m' || 'd3m' || 'zanm' || 'cubem' || 'ottd' || 'odamexm' || 'gs2' => kind,
      'gs1' || 'gsm' => 'gs1',
      'dp' => 'game:$gameKey',
      _ => null,
    };

final RegExp _gameKeyRx = RegExp(r'^[A-Za-z0-9_.\-]{1,40}:[A-Za-z0-9]{1,40}$');

/// 03 rule 61: the GameSpy name and key the user gave game [key] (`gamekey:KEY = name:KEY`); '' when none or not valid.
String userGameKey(Catalog c, String key) {
  final v = (c.userMasters['gamekey:$key'] ?? const <String>[]).firstOrNull?.trim() ?? '';
  return _gameKeyRx.hasMatch(v) ? v : '';
}

/// 03 rules 63, 63a: the source a scan of [d] asks: its built-in one; without one (none, or "steam") the source its own
/// slot `game:KEY` gives: a valid entry of the user's, for a GameSpy game the user's game key. A game with neither keeps
/// its source (none).
String scanSource(Catalog c, GameDef d) {
  if (d.onlineSource.isNotEmpty && d.onlineSource != 'steam') return d.onlineSource;
  final gs = d.family == 'gs1' || d.family == 'gs3';
  final own = userSlotEntries(c, 'game:${d.key}', parts: d.family == 'q3' ? 3 : 2);
  final key = gs ? userGameKey(c, d.key) : '';
  if (gs ? key.isEmpty : own.isEmpty) return d.onlineSource;
  final s = effectiveSource(d, own, gameKey: key);
  return s.isEmpty ? d.onlineSource : s;
}

/// 03 rules 61, 62: the user's entries of [slot] (`masters:` of games_user.yml) as a scan asks them: checked, at most
/// 20, the first [parts] of host/port/arg, one port. Empty: the built-in list is asked.
List<String> userSlotEntries(Catalog c, String slot, {int parts = 2}) => <String>{
      for (final e in cleanMasterEntries(c.userMasters[slot] ?? const <String>[])) e.split('/').take(parts).map((x) => x.split('+').first).join('/'),
    }.toList();
