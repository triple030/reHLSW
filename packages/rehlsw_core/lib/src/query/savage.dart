/// Savage: The Battle for Newerth: 9E 4C 23 00 00 CE + id, answer items FF key FE value (02-queries rule 60a).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'native.dart';
import 'record.dart';

final Uint8List savageRequest = Uint8List.fromList([0x9E, 0x4C, 0x23, 0x00, 0x00, 0xCE, 0x01, 0x02, 0x03, 0x04]);
const List<int> savageAnswerHead = [0x9E, 0x4C, 0x23, 0x00, 0x00, 0xCF];
const int savageMaxPacket = 2048, savageMaxItems = 64, savageMaxKey = 32, savageMaxValue = 1024;

/// Colour codes out: clan icons `^clan N^`, `^` + 3 digits, `^` + a letter; blanks squeezed.
String savageText(String s) => s.replaceAll(_clanRx, '').replaceAll(_colourRx, '').replaceAll(_blanksRx, ' ').trim();

final RegExp _clanRx = RegExp(r'\^clan \d{1,9}\^');
final RegExp _colourRx = RegExp(r'\^(\d{3}|[a-zA-Z])');
final RegExp _blanksRx = RegExp(r' {2,}');

bool isSavageAnswer(int i, Uint8List b) => startsWithBytes(b, savageAnswerHead) && b.length > 11;

NativeAnswer? buildSavage(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final b = r[0];
  if (b == null || !isSavageAnswer(0, b) || b.length > savageMaxPacket || b.last != 0) return null;
  final start = indexOfByte(b, 0xFF, 6);
  if (start < 0) return null;
  final items = <(String, String)>[];
  var p = start;
  while (p < b.length - 1 && items.length < savageMaxItems) {
    var e = indexOfByte(b, 0xFF, p + 1);
    if (e < 0) e = b.length - 1;
    final sep = indexOfByte(b, 0xFE, p + 1);
    if (sep > p && sep < e) {
      final k = latin1Of(b, p + 1, sep);
      final v = rawText(String.fromCharCodes(Uint8List.sublistView(b, sep + 1, e).where((c) => c != 0)), RawText.q3);
      if (k.isNotEmpty && k.length <= savageMaxKey) items.add((k, v.length > savageMaxValue ? v.substring(0, savageMaxValue) : v));
    }
    p = e;
  }
  String it(String k) {
    for (final x in items) {
      if (x.$1 == k) return x.$2;
    }
    return '';
  }

  final mx = int.tryParse(it('cmax')) ?? 0, np = int.tryParse(it('cnum')) ?? 0;
  final rules = [for (final x in items) if (x.$1 != 'name' && x.$1 != 'players') (x.$1, TextSafe.clean(savageText(x.$2), 300))];
  final playersRaw = it('players');
  final players = <PlayerInfo>[
    if (np > 0 && playersRaw.isNotEmpty)
      for (final p in playersRaw.split(RegExp(r'[\n\r\t,]+')).take(128))
        if (savageText(p).isNotEmpty) PlayerInfo(TextSafe.clean(savageText(p), 64), 0, ''),
  ];
  final raw = ciMap<String>()..addEntries([for (final x in rules) MapEntry(x.$1, x.$2)]);
  final f = nativeRecord(d, savageText(it('name')), np < mx ? np : mx, mx, it('world'), ping, from, it('pass') == '1', it('gametype'),
      savageText(it('ver')), raw);
  return NativeAnswer(f, players, rules);
}
