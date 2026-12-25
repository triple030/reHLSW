/// The mode of an A2S answer from its game description (02 rule 18a): what the server names beyond its game.
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import 'record.dart';

final Expando<(int, Set<String>)> _plainOf = Expando<(int, Set<String>)>('plain descriptions');
final Expando<(int, Map<String, Set<String>>)> _modsOf = Expando<(int, Map<String, Set<String>>)>('mod names by folder');

final RegExp _wsRx = RegExp(r'\s+');
final RegExp _parenTailRx = RegExp(r'\s*\([^)]*\)$');
final RegExp _compactRx = RegExp(r'[\s\-]+');
final RegExp _rehldsWonRx = RegExp(r'^rehldswon\b');

bool _isLowerAlnum(int c) => (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39);

String _norm(String s) => s.toLowerCase().replaceAll(_wsRx, ' ').trim();

/// Game names and their keywords: a description that only names a game.
Set<String> _plain(Catalog c) {
  final cached = _plainOf[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final s = {
    for (final g in c.games) ...[
      _norm(g.name),
      _norm(g.name.replaceFirst(_parenTailRx, '')),
      for (final t in g.titles) _norm(t),
    ],
  }..remove('');
  _plainOf[c] = (c.generation, s);
  return s;
}

/// The mod names of the join templates by folder (any template).
Map<String, Set<String>> _mods(Catalog c) {
  final cached = _modsOf[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final out = <String, Set<String>>{};
  final t = c.sections['join-templates'];
  final mods = t is Map ? t['mods'] : null;
  if (mods is Map) {
    for (final m in mods.values) {
      if (m is! Map) continue;
      m.forEach((k, v) {
        if (k is String && v is String) (out[_norm(k)] ??= <String>{}).add(_norm(v));
      });
    }
  }
  _modsOf[c] = (c.generation, out);
  return out;
}

/// The mode of [f]: its own mode when it has one; else its description when that says more than the game: not a game
/// name or keyword, not the folder or its mod name, not the start of the game's own name ("Counter-Strike" of "Counter-Strike 1.6").
String descMode(Catalog c, GameDef d, ServerRecord f) {
  if (f.mode.isNotEmpty) return f.mode;
  // the cleaner keeps U+0001 (notice marker, 16 X10); a mode shows none
  final desc = f.desc.replaceAll('\u0001', '').trim();
  final n = _norm(desc);
  final folder = _norm(f.folder);
  final compact = n.replaceAll(_compactRx, '');
  if (n.isEmpty ||
      n == folder ||
      compact == 'counterstrike' ||
      _rehldsWonRx.hasMatch(n) ||
      _plain(c).contains(n) ||
      (_mods(c)[folder]?.contains(n) ?? false)) return '';
  bool matchesGameName(String name) {
    final g = _norm(name);
    return g.startsWith(n) && (g.length == n.length || !_isLowerAlnum(g.codeUnitAt(n.length)));
  }

  if (matchesGameName(d.name) || (f.game != d.name && matchesGameName(f.game))) return '';
  // cut as every mode (rule 84), never inside a character
  return desc.runes.length > 64 ? String.fromCharCodes(desc.runes.take(64)) : desc;
}
