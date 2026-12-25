import 'package:rehlsw_core/rehlsw_core.dart' show Catalog, GameIcons;

import '../widgets/paint.dart' show GameIcon;

/// Opens Settings on Master Servers at a game (08 G23c); set by the app, null in tests.
void Function(String gameKey)? openMasterServers;

final Expando<GameIcons> _iconsOf = Expando<GameIcons>();

/// The picture of a game key (and of the mod an entry starts, 08 G6a: a Counter-Strike entry of hl.exe shows Counter-Strike):
/// the mod's, its own, else the core's parent ([GameIcons.parentOf]), as every other list; "" when none (a neutral mark).
String gameIconOf(Catalog catalog, String Function(String gameName, [String folder, String entry]) iconOf, String key, [String mod = '', String entry = '']) {
  final d = catalog.byKey(key);
  if (d == null) {
    return '';
  }
  for (final n in <String>[if (mod.isNotEmpty) iconOf(d.name, mod, entry), iconOf(d.name, '', entry)]) {
    if (GameIcon.exists(n)) {
      return n;
    }
  }
  return (_iconsOf[catalog] ??= GameIcons(catalog)).parentOf(d.name, GameIcon.exists);
}
