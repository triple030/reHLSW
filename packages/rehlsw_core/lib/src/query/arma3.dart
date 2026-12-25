/// Arma 3 required mods (02 rule 26): the rules answer (A2S_RULES) holds a binary block cut into
/// chunks; a chunk's name is two bytes (number, count), its value a piece of the block with 0, 1 and 255 escaped as
/// 01 03, 01 01 and 01 02. Block version 3: version, cut flag, 2 bytes DLC flags, difficulty byte, crosshair byte, a 4 byte
/// hash per set DLC flag, then the mods: count, per mod hash (4), a byte (low 4 bits the id length, 0x10 a creator DLC),
/// the id (little endian), the name length, the name. Other versions: the mod table is looked for by its structure.
/// Bounded: 64 KiB block, 200 mods, names 80.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/text.dart';

class Arma3Mod {
  const Arma3Mod(this.hash, this.id, this.name, {this.dlc = false});
  final int hash;

  /// The Workshop id, or the Steam app id of a creator DLC.
  final int id;
  final String name;
  final bool dlc;
}

class Arma3Info {
  const Arma3Info(this.version, this.cut, this.dlcFlags, this.thirdPerson, this.advancedFlight, this.crosshair, this.aiLevel, this.difficulty, this.mods);
  final int version, dlcFlags, aiLevel, difficulty;
  final bool cut, thirdPerson, advancedFlight, crosshair;
  final List<Arma3Mod> mods;
}

/// Official DLCs: flag, name, Steam app id (0: free or part of another).
const List<(int, String, int)> arma3Dlcs = [
  (0x001, 'Karts', 288520), (0x002, 'Marksmen', 332350), (0x004, 'Helicopters', 304380), (0x008, 'Zeus', 0), //
  (0x010, 'Apex', 395180), (0x020, 'Jets', 601670), (0x040, 'Laws of War', 571710), (0x080, 'Argo', 0), //
  (0x100, 'Tac-Ops', 744950), (0x200, 'Tanks', 798390), (0x400, 'Contact', 1021790), (0x800, 'Livonia', 0),
];

/// Whether a mod is on this computer (the app sets it from the Steam Workshop folders); null: not known.
bool? Function(Arma3Mod m)? arma3Have;

const int _maxBlock = 64 * 1024, _maxMods = 200;

List<int> _unescape(List<int> b) {
  final o = <int>[];
  for (var i = 0; i < b.length; i++) {
    if (b[i] == 1 && i + 1 < b.length) {
      i++;
      o.add(switch (b[i]) { 1 => 1, 2 => 0xFF, 3 => 0, _ => b[i] });
    } else {
      o.add(b[i]);
    }
  }
  return o;
}

/// The block of a whole rules answer (FF FF FF FF 45 ...); null: no rules answer or chunks missing.
Uint8List? arma3Block(Uint8List rules) {
  if (rules.length < 7 || rules[4] != 0x45) return null;
  final parts = <int, List<int>>{};
  var total = 0, q = 7;
  while (q < rules.length && parts.length <= 255) {
    var e = rules.indexOf(0, q);
    if (e < 0) break;
    final name = rules.sublist(q, e);
    q = e + 1;
    e = rules.indexOf(0, q);
    if (e < 0) e = rules.length;
    final val = rules.sublist(q, e);
    q = e + 1;
    if (name.length != 2 || name[0] == 0 || name[1] == 0 || name[0] > name[1]) continue;
    if (name[1] > total) total = name[1];
    parts[name[0]] = _unescape(val);
  }
  if (total == 0 || parts.length != total) return null;
  final out = BytesBuilder(copy: false);
  for (final k in (parts.keys.toList()..sort())) {
    out.add(parts[k]!);
    if (out.length > _maxBlock) return null;
  }
  return out.takeBytes();
}

bool _readable(Uint8List b, int at, int len) {
  for (var i = at; i < at + len; i++) {
    if (b[i] < 0x20 || b[i] == 0x7F) return false;
  }
  return len > 0;
}

List<Arma3Mod>? _modsAt(Uint8List b, int i) {
  if (i >= b.length) return null;
  final count = b[i];
  if (count > _maxMods) return null;
  final res = <Arma3Mod>[];
  var p = i + 1;
  for (var m = 0; m < count; m++) {
    if (p + 6 > b.length) return null;
    final hash = b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24;
    final idLen = b[p + 4] & 0x0F;
    final dlc = (b[p + 4] & 0x10) != 0;
    if (idLen < 1 || idLen > 7 || p + 5 + idLen + 1 > b.length) return null;
    var id = 0;
    for (var k = idLen - 1; k >= 0; k--) {
      id = id * 256 + b[p + 5 + k];
    }
    final nl = b[p + 5 + idLen];
    final ns = p + 6 + idLen;
    if (nl > 80 || ns + nl > b.length || (nl == 0 && !dlc) || (nl > 0 && !_readable(b, ns, nl))) return null;
    final name = nl == 0 ? 'DLC $id' : TextSafe.clean(utf8.decode(b.sublist(ns, ns + nl), allowMalformed: true), 80);
    res.add(Arma3Mod(hash, id, name, dlc: dlc));
    p = ns + nl;
  }
  return res;
}

/// Header and mods of a block. Version 3 field by field; otherwise only the mods (looked for).
Arma3Info arma3Read(Uint8List b) {
  if (b.length >= 6 && b[0] == 3) {
    final dlc = b[2] | b[3] << 8;
    var bits = 0;
    for (var x = dlc; x != 0; x >>= 1) {
      bits += x & 1;
    }
    final mods = _modsAt(b, 6 + 4 * bits);
    if (mods != null) {
      return Arma3Info(3, b[1] != 0, dlc, (b[4] & 0x80) != 0, (b[4] & 0x40) != 0, (b[5] & 1) != 0, b[4] >> 3 & 7, b[4] & 7, mods);
    }
  }
  var found = const <Arma3Mod>[];
  for (var i = 0; i < b.length; i++) {
    final m = _modsAt(b, i);
    if (m != null && m.isNotEmpty) {
      found = m;
      break;
    }
  }
  return Arma3Info(b.isEmpty ? 0 : b[0], false, 0, false, false, false, 0, 0, found);
}

/// The readable lines that replace the binary rules (old `Arma3.Lines`): "mod 0" the summary, one line per mod with its
/// state when [have] knows it, the Workshop and DLC ids; version 3 also the DLCs and the settings.
List<(String, String)> arma3Lines(Arma3Info info, {bool? Function(Arma3Mod m)? have}) {
  final l = <(String, String)>[];
  var missing = 0;
  final mods = info.mods;
  for (var i = 0; i < mods.length; i++) {
    final h = have?.call(mods[i]);
    if (h == false) missing++;
    final state = h == null ? '' : (h ? ' (installed)' : ' (missing)');
    l.add(('${mods[i].dlc ? 'dlc' : 'mod'} ${i + 1}$state', mods[i].name));
  }
  l.insert(0, ('mod 0', mods.isEmpty ? 'none required' : have == null ? '${mods.length} required' : '${mods.length} required, $missing missing'));
  final ws = [for (final m in mods) if (!m.dlc) m.id];
  final dl = [for (final m in mods) if (m.dlc) m.id];
  if (ws.isNotEmpty) l.add(('workshop ids', ws.join(' ')));
  if (dl.isNotEmpty) l.add(('dlc app ids', dl.join(' ')));
  if (info.version == 3) {
    final names = [for (final d in arma3Dlcs) if (info.dlcFlags & d.$1 != 0) d.$2];
    l.add(('dlc on server', names.isEmpty ? 'none' : names.join(', ')));
    l.add((
      'settings',
      'difficulty ${info.difficulty}, AI ${info.aiLevel}, 3rd person ${info.thirdPerson ? 'on' : 'off'}, '
          'crosshair ${info.crosshair ? 'on' : 'off'}, adv. flight ${info.advancedFlight ? 'on' : 'off'}',
    ));
    if (info.cut) l.add(('note', 'the server cut its list (too long for one packet)'));
  }
  return l;
}

/// Official Arma 3 Creator DLC Steam AppIDs mapped to their `-mod=` folder names.
const Map<int, String> arma3CreatorDlcFolders = <int, String>{
  1042220: 'GM',
  1227700: 'VN',
  1294440: 'CSLA',
  1681170: 'WS',
  1175380: 'SPE',
  2647760: 'RF',
  2647830: 'EF',
};

/// Status notice when an Arma 3 server truncated its A2S_RULES mod list.
const String arma3CutModsNotice =
    'This server cut its mod list (too long for one query packet). Some required mods may be missing.';

/// Join (07 J7b): `-mod=` with the Workshop folders and installed Creator DLCs of
/// the server's required mods; when mods or creator DLCs are missing, the question "Mods missing" (Join anyway, Cancel).
/// '' = nothing to add, null = Cancel.
Future<String?> arma3JoinArg(
  List<Arma3Mod>? mods, {
  required String? Function(int id) folder,
  required bool Function(int app) owned,
  required Future<String> Function(String title, String text, List<String> buttons) ask,
  String? Function(int app)? dlcFolder,
  bool cut = false,
  void Function(String text)? onNotice,
}) async {
  if (cut) onNotice?.call(arma3CutModsNotice);
  if (mods == null || mods.isEmpty) return '';
  final paths = <String>[];
  final missing = <Arma3Mod>[];
  for (final m in mods) {
    if (m.dlc) {
      final dir = dlcFolder?.call(m.id) ?? (owned(m.id) ? (arma3CreatorDlcFolders[m.id] ?? folder(m.id)) : null);
      if (dir != null && dir.isNotEmpty) {
        paths.add(dir);
      } else if (!owned(m.id)) {
        missing.add(m);
      }
    } else {
      final p = folder(m.id);
      if (p != null && p.isNotEmpty) {
        paths.add(p);
      } else {
        missing.add(m);
      }
    }
  }
  final arg = paths.isEmpty ? '' : '-mod=${paths.join(';')}';
  if (missing.isEmpty) return arg;
  final names = missing.take(4).map((m) => m.name).join(', ') + (missing.length > 4 ? ', ...' : '');
  final b = await ask('Mods missing',
      '${missing.length} of ${mods.length} mods of this server are not installed: $names. Without them the mission will not load.',
      const ['Join anyway', 'Cancel']);
  return b == 'Join anyway' ? arg : null;
}
