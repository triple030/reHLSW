/// Unit tests for stock map tables, wildcard matching, admin-mod detection, and SteamID conversion.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  group('rcon_maps', () {
    test('provides stock maps by game key and Steam AppID and merges with server maps without duplicates', () {
      expect(stockMapsForGame('cs2'), containsAll(['de_dust2', 'de_mirage', 'de_anubis']));
      expect(stockMapsForGame('', appId: 730), contains('de_ancient'));
      expect(stockMapsForGame('tf2'), contains('ctf_2fort'));
      expect(stockMapsForGame('l4d2'), contains('c1m1_hotel'));
      expect(stockMapsForGame('dods'), contains('dod_avalanche'));
      expect(stockMapsForGame('hl2dm'), contains('dm_overwatch'));
      expect(stockMapsForGame('cs16'), contains('cs_office'));
      expect(stockMapsForGame('hl1'), contains('crossfire'));
      expect(stockMapsForGame('css'), contains('de_aztec'));
      expect(stockMapsForGame('csgo'), contains('de_cache'));

      final merged = mergeServerAndStockMaps(['de_custom1', 'DE_DUST2'], gameOrMod: 'cs2');
      expect(merged.first, 'de_custom1');
      expect(merged.where((m) => m.toLowerCase() == 'de_dust2').length, 1);
      expect(merged, contains('de_mirage'));
    });

    test('matches * and ? wildcards case-insensitively without regex backtracking', () {
      expect(matchesMapWildcard('de_dust2', 'de_*'), isTrue);
      expect(matchesMapWildcard('DE_DUST2', 'de_dust?'), isTrue);
      expect(matchesMapWildcard('de_dust', 'de_dust?'), isFalse);
      expect(matchesMapWildcard('cs_office', '*off*'), isTrue);
      expect(matchesMapWildcard('c1m1_hotel', 'c?m?_?????'), isTrue);
      expect(matchesMapWildcard('a' * 200, '*a*a*a*a*a*b'), isFalse);

      final filtered = filterMapsByWildcard(['de_dust2', 'de_nuke', 'cs_office'], 'de_*');
      expect(filtered, ['de_dust2', 'de_nuke']);
    });

    test('detects amx_map, sm_map, and default changelevel/map from server rules', () {
      expect(detectMapChangeCommand({'amxmodx_version': '1.9.0'}), 'amx_map');
      expect(detectMapChangeCommand({'sourcemod_version': '1.11.0'}), 'sm_map');
      expect(detectMapChangeCommand({'mp_timelimit': '30'}), 'changelevel');
      expect(detectMapChangeCommand({'mp_timelimit': '30'}, defaultCommand: 'map'), 'map');
    });
  });

  group('steam_id', () {
    test('converts accurately between SteamID2 (0 and 1), SteamID3, SteamID64, and profile URL', () {
      final from2 = SteamId.tryParse('STEAM_0:1:123456')!;
      final from2u1 = SteamId.tryParse('STEAM_1:1:123456')!;
      final from3 = SteamId.tryParse('[U:1:246913]')!;
      final from64 = SteamId.tryParse('76561197960512641')!;

      expect(from2, from2u1);
      expect(from2, from3);
      expect(from2, from64);
      expect(from2.accountId, 246913);
      expect(from2.steam2, 'STEAM_0:1:123456');
      expect(from2.steam2Universe1, 'STEAM_1:1:123456');
      expect(from2.steam3, '[U:1:246913]');
      expect(from2.steam64String, '76561197960512641');
      expect(from2.profileUrl, 'https://steamcommunity.com/profiles/76561197960512641');
    });

    test('rejects invalid, LAN, bot, HLTV, and out-of-range inputs', () {
      for (final bad in ['', 'BOT', 'HLTV', 'STEAM_ID_LAN', 'STEAM_ID_PENDING', '12345', '76561197960265727', 'STEAM_0:2:10']) {
        expect(SteamId.tryParse(bad), isNull, reason: bad);
      }
    });
  });
}
