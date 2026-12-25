/// 02 rule 18a: the mode of an A2S answer from its description (the Steam browser shows it as Game).
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/desc_mode.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final c = shippedCatalog();
  ServerRecord rec(String game, String desc, {String folder = 'valve', String mode = ''}) => ServerRecord(
        name: 'x', game: game, players: 0, max: 32, map: 'crossfire', pingMs: 30, host: '198.51.100.1', port: 27015, //
        folder: folder, desc: desc, mode: mode);
  String hl(String desc, {String folder = 'valve'}) => descMode(c, c.byKey('halflife_steam')!, rec('Half-Life (Steam)', desc, folder: folder));

  test('a description beyond the game is the mode (Half-Life servers of the Steam browser)', () {
    expect(hl('BaseQ.fr | Team DM'), 'BaseQ.fr | Team DM');
    expect(hl('BaseQ.fr | Crossfire 24/7'), 'BaseQ.fr | Crossfire 24/7');
    expect(hl('Hosted by STRONG-HOST.DE'), 'Hosted by STRONG-HOST.DE');
    expect(hl('AG FFA', folder: 'ag'), 'AG FFA');
    expect(hl('Zombie Escape', folder: 'cstrike'), 'Zombie Escape');
    expect(hl('\u0001\u0001\u0001\u0001FRAGLIMIT.RU', folder: 'cstrike'), 'FRAGLIMIT.RU', reason: 'live 2026-12-03: notice markers before the text');
  });

  test('a description that only names the game, a mod or the folder is no mode', () {
    expect(hl('Half-Life'), '');
    expect(hl('half-life '), '', reason: 'case and blanks');
    expect(hl('Counter-Strike', folder: 'cstrike'), '');
    expect(hl('Day of Defeat', folder: 'dod'), '');
    expect(hl('valve'), '');
    expect(hl(''), '');
    final cs = c.byKey('counterstrike16')!;
    expect(descMode(c, cs, rec(cs.name, 'Counter-Strike', folder: 'cstrike')), '', reason: 'the start of the game name');
    final tf2 = c.byKey('teamfortress2')!;
    expect(descMode(c, tf2, rec(tf2.name, 'Team Fortress', folder: 'tf')), '');
  });

  test('Garry\'s Mod: the description is its game mode', () {
    final g = c.byKey('garrysmod')!;
    expect(descMode(c, g, rec(g.name, 'Trouble in Terrorist Town', folder: 'garrysmod')), 'Trouble in Terrorist Town');
    expect(descMode(c, g, rec(g.name, 'Sandbox', folder: 'garrysmod')), 'Sandbox');
  });

  test('a mode of a modeFrom rule stays; the description is cut at 64 characters', () {
    final d = c.byKey('halflife_steam')!;
    expect(descMode(c, d, rec(d.name, 'BaseQ.fr | Team DM', mode: 'Deathmatch')), 'Deathmatch');
    final long = 'x' * 70;
    expect(descMode(c, d, rec(d.name, long)), 'x' * 64);
    expect(descMode(c, d, rec(d.name, '${'a' * 63}\u{1F600}b')).runes.length, 64, reason: 'never inside a character');
  });
}
