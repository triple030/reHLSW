import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show parseSourceInfo;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List _a2sInfoPacket({
  required String name,
  required String map,
  required String folder,
  required String desc,
  required int appId,
  int players = 50,
  int max = 100,
}) {
  final b = BytesBuilder()
    ..add([0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17])
    ..add(name.codeUnits)
    ..addByte(0)
    ..add(map.codeUnits)
    ..addByte(0)
    ..add(folder.codeUnits)
    ..addByte(0)
    ..add(desc.codeUnits)
    ..addByte(0)
    ..add([appId & 0xFF, (appId >> 8) & 0xFF])
    ..add([players, max, 0, 0x64, 0x6C, 0, 1])
    ..add('1.0.0.0'.codeUnits)
    ..addByte(0)
    ..addByte(0x01) // EDF: 64-bit gameId
    ..add([
      appId & 0xFF,
      (appId >> 8) & 0xFF,
      (appId >> 16) & 0xFF,
      0,
      0,
      0,
      0,
      0,
    ]);
  return b.takeBytes();
}

void main() {
  group('Hell Let Loose detection', () {
    test('matches game name, game key, gamedir, and Steam AppID', () {
      expect(isHllGameName('Hell Let Loose'), isTrue);
      expect(isHllGameName('hellletloose'), isTrue);
      expect(isHllGameName(' HELL LET LOOSE '), isTrue);
      expect(isHllGameName('Left 4 Dead 2'), isFalse);

      expect(isHllServer('Hell Let Loose'), isTrue);
      expect(isHllServer('hellletloose'), isTrue);
      expect(isHllServer('', gamedir: 'hlldir'), isTrue);
      expect(isHllServer('', appId: 686810), isTrue);
      expect(isHllServer('Counter-Strike 2', gamedir: 'csgo', appId: 730), isFalse);
    });
  });

  group('Hell Let Loose map codes (52 live codes + collision + formatting)', () {
    // 52 live HLL map codes: (rawCode, expectedDisplay, expectedDetail, expectedMode)
    const liveCodes = <(String, String, String, String)>[
      // Exact DEV_R Stalingrad Skirmish collision
      ('DEV_R_DAY_SKM', 'Stalingrad', 'Stalingrad (DEV_R_DAY_SKM)', 'Skirmish'),
      ('DEV_R_OVERCAST_SKM', 'Stalingrad (Overcast)', 'Stalingrad, Overcast (DEV_R_OVERCAST_SKM)', 'Skirmish'),
      // Lake Balaton (all other DEV_R*)
      ('DEV_R', 'Lake Balaton', 'Lake Balaton (DEV_R)', ''),
      ('DEV_R_Day', 'Lake Balaton', 'Lake Balaton (DEV_R_Day)', ''),
      ('DEV_R_Dawn', 'Lake Balaton (Dawn)', 'Lake Balaton, Dawn (DEV_R_Dawn)', ''),
      ('DEV_R_Dusk', 'Lake Balaton (Dusk)', 'Lake Balaton, Dusk (DEV_R_Dusk)', ''),
      ('DEV_R_Night', 'Lake Balaton (Night)', 'Lake Balaton, Night (DEV_R_Night)', ''),
      ('DEV_R_Overcast', 'Lake Balaton (Overcast)', 'Lake Balaton, Overcast (DEV_R_Overcast)', ''),
      ('DEV_R_BLT', 'Lake Balaton', 'Lake Balaton (DEV_R_BLT)', ''),
      ('DEV_R_SKM', 'Lake Balaton', 'Lake Balaton (DEV_R_SKM)', 'Skirmish'),
      ('DEV_R_CON', 'Lake Balaton', 'Lake Balaton (DEV_R_CON)', 'Conquest'),
      // Carentan
      ('CT', 'Carentan', 'Carentan (CT)', ''),
      ('CT_N', 'Carentan (Night)', 'Carentan, Night (CT_N)', ''),
      ('CT_OffensiveUS', 'Carentan', 'Carentan (CT_OffensiveUS)', 'Offensive'),
      ('DEV_F', 'Carentan', 'Carentan (DEV_F)', ''),
      ('DEV_F_SKM', 'Carentan', 'Carentan (DEV_F_SKM)', 'Skirmish'),
      // Driel
      ('Driel', 'Driel', 'Driel', ''),
      ('Driel_N', 'Driel (Night)', 'Driel, Night (Driel_N)', ''),
      ('Driel_SMK', 'Driel', 'Driel (Driel_SMK)', 'Skirmish'),
      ('DEV_C_Night', 'Driel (Night)', 'Driel, Night (DEV_C_Night)', ''),
      // El Alamein
      ('elalamein', 'El Alamein', 'El Alamein (elalamein)', ''),
      ('elalamein_Dusk', 'El Alamein (Dusk)', 'El Alamein, Dusk (elalamein_Dusk)', ''),
      ('DEV_D_Skirmish', 'El Alamein', 'El Alamein (DEV_D_Skirmish)', 'Skirmish'),
      // Elsenborn Ridge
      ('DEV_N', 'Elsenborn Ridge', 'Elsenborn Ridge (DEV_N)', ''),
      ('DEV_N_Morning', 'Elsenborn Ridge (Morning)', 'Elsenborn Ridge, Morning (DEV_N_Morning)', ''),
      ('DEV_N_SKM_Night', 'Elsenborn Ridge (Night)', 'Elsenborn Ridge, Night (DEV_N_SKM_Night)', 'Skirmish'),
      // Foy
      ('Foy', 'Foy', 'Foy', ''),
      ('Foy_Night', 'Foy (Night)', 'Foy, Night (Foy_Night)', ''),
      ('DEV_B_OffensiveGER', 'Foy', 'Foy (DEV_B_OffensiveGER)', 'Offensive'),
      // Hill 400
      ('Hill400', 'Hill 400', 'Hill 400 (Hill400)', ''),
      ('DEV_H_Dusk', 'Hill 400 (Dusk)', 'Hill 400, Dusk (DEV_H_Dusk)', ''),
      // Hurtgen Forest
      ('Hurtgen', 'Hurtgen Forest', 'Hurtgen Forest (Hurtgen)', ''),
      ('Hurtgen_N', 'Hurtgen Forest (Night)', 'Hurtgen Forest, Night (Hurtgen_N)', ''),
      // Juno Beach
      ('DEV_P', 'Juno Beach', 'Juno Beach (DEV_P)', ''),
      ('DEV_P_Overcast', 'Juno Beach (Overcast)', 'Juno Beach, Overcast (DEV_P_Overcast)', ''),
      // Kharkov
      ('Kharkov', 'Kharkov', 'Kharkov', ''),
      ('DEV_A_Night', 'Kharkov (Night)', 'Kharkov, Night (DEV_A_Night)', ''),
      // Kursk
      ('Kursk', 'Kursk', 'Kursk', ''),
      ('Kursk_N', 'Kursk (Night)', 'Kursk, Night (Kursk_N)', ''),
      // Mortain
      ('Mortain_SKM_Overcast', 'Mortain (Overcast)', 'Mortain, Overcast (Mortain_SKM_Overcast)', 'Skirmish'),
      ('DEV_G_E', 'Mortain (Dusk)', 'Mortain, Dusk (DEV_G_E)', ''),
      ('DEV_Z_O', 'Mortain (Overcast)', 'Mortain, Overcast (DEV_Z_O)', ''),
      // Omaha Beach
      ('Omaha', 'Omaha Beach', 'Omaha Beach (Omaha)', ''),
      ('DEV_L_OffensiveUS', 'Omaha Beach', 'Omaha Beach (DEV_L_OffensiveUS)', 'Offensive'),
      // Purple Heart Lane
      ('PHL_Rain', 'Purple Heart Lane (Rain)', 'Purple Heart Lane, Rain (PHL_Rain)', ''),
      ('DEV_K_N', 'Purple Heart Lane (Night)', 'Purple Heart Lane, Night (DEV_K_N)', ''),
      // Remagen
      ('Remagen_N', 'Remagen (Night)', 'Remagen, Night (Remagen_N)', ''),
      ('DEV_J_Evening', 'Remagen (Dusk)', 'Remagen, Dusk (DEV_J_Evening)', ''),
      // Smolensk
      ('DEV_Q_Dusk', 'Smolensk (Dusk)', 'Smolensk, Dusk (DEV_Q_Dusk)', ''),
      ('smolensk_conquest_day', 'Smolensk', 'Smolensk (smolensk_conquest_day)', 'Conquest'),
      ('Smolensk_Conquest_Day', 'Smolensk', 'Smolensk (Smolensk_Conquest_Day)', 'Conquest'),
      ('smolensk', 'Smolensk', 'Smolensk', ''),
      // St. Marie du Mont
      ('StMarie_Day', 'St. Marie du Mont', 'St. Marie du Mont (StMarie_Day)', ''),
      ('DEV_M_N', 'St. Marie du Mont (Night)', 'St. Marie du Mont, Night (DEV_M_N)', ''),
      ('DEV_E_OffensiveGER', 'St. Marie du Mont', 'St. Marie du Mont (DEV_E_OffensiveGER)', 'Offensive'),
      // Sainte-Mere-Eglise
      ('SME', 'Sainte-Mere-Eglise', 'Sainte-Mere-Eglise (SME)', ''),
      ('SME_N', 'Sainte-Mere-Eglise (Night)', 'Sainte-Mere-Eglise, Night (SME_N)', ''),
      ('DEV_I_SKM', 'Sainte-Mere-Eglise', 'Sainte-Mere-Eglise (DEV_I_SKM)', 'Skirmish'),
      // Stalingrad
      ('Stalin', 'Stalingrad', 'Stalingrad (Stalin)', ''),
      // Tobruk
      ('DEV_O_Morning', 'Tobruk (Morning)', 'Tobruk, Morning (DEV_O_Morning)', ''),
      // Utah Beach
      ('Utah', 'Utah Beach', 'Utah Beach (Utah)', ''),
      // Seelow Heights
      ('DEV_S_Dawn', 'Seelow Heights (Dawn)', 'Seelow Heights, Dawn (DEV_S_Dawn)', ''),
    ];

    test('parses all live map codes with exact display, detail, and mode values', () {
      expect(liveCodes.length, greaterThanOrEqualTo(52));
      for (final (raw, wantDisplay, wantDetail, wantMode) in liveCodes) {
        expect(displayMapName('Hell Let Loose', raw), wantDisplay, reason: 'display $raw');
        expect(displayMapName('hellletloose', raw), wantDisplay, reason: 'key display $raw');
        expect(detailMapName('Hell Let Loose', raw), wantDetail, reason: 'detail $raw');
        expect(detailMapName('Hell Let Loose', raw), isNot(contains('((')), reason: 'no double parens $raw');
        expect(hllModeFromMap(raw), wantMode, reason: 'mode $raw');
      }
    });

    test('handles case-insensitivity and leaves non-HLL or unknown maps untouched', () {
      expect(displayMapName('Hell Let Loose', 'dev_r_day_skm'), 'Stalingrad');
      expect(displayMapName('Hell Let Loose', 'dev_r_overcast_skm'), 'Stalingrad (Overcast)');
      expect(displayMapName('Hell Let Loose', 'dev_r_dawn'), 'Lake Balaton (Dawn)');
      expect(displayMapName('Hell Let Loose', 'custom_map_xyz'), 'custom_map_xyz');
      expect(detailMapName('Hell Let Loose', 'custom_map_xyz'), 'custom_map_xyz');
      expect(displayMapName('Counter-Strike 2', 'DEV_R_Dawn'), 'DEV_R_Dawn');
      expect(detailMapName('Counter-Strike 2', 'SME'), 'SME');
    });
  });

  group('ServerRow and feed/query integration for HLL', () {
    test('ServerRow displayMap, mapFold, and mapSearchHaystack match raw codes and human names', () {
      final cat = Rig.catalog;
      final r1 = ServerRow(name: 'EU HLL 1', game: 'Hell Let Loose', map: 'DEV_R_Dawn', folder: 'hlldir');
      final r2 = ServerRow(name: 'EU HLL 2', game: 'Hell Let Loose', map: 'CT', folder: 'hlldir');
      final r3 = ServerRow(name: 'EU HLL 3', game: 'Hell Let Loose', map: 'SME_N', folder: 'hlldir');
      final r4 = ServerRow(name: 'EU HLL 4', game: 'Hell Let Loose', map: 'DEV_R_DAY_SKM', folder: 'hlldir');

      expect(r1.isHllRow, isTrue);
      expect(r1.displayMap, 'Lake Balaton (Dawn)');
      expect(r2.displayMap, 'Carentan');
      expect(r3.displayMap, 'Sainte-Mere-Eglise (Night)');
      expect(r4.displayMap, 'Stalingrad');

      bool matches(ServerRow r, String query) => (ServerFilter()..map = query).match(r, cat);
      expect(matches(r1, 'DEV_R'), isTrue);
      expect(matches(r1, 'Lake Balaton'), isTrue);
      expect(matches(r1, 'Dawn'), isTrue);
      expect(matches(r2, 'CT'), isTrue);
      expect(matches(r2, 'Carentan'), isTrue);
      expect(matches(r3, 'SME'), isTrue);
      expect(matches(r3, 'Sainte-Mere-Eglise'), isTrue);
      expect(matches(r4, 'Stalingrad'), isTrue);
      expect(matches(r4, 'Skirmish'), isTrue);

      final sorted = sortRows(<ServerRow>[r1, r3, r2, r4], 'map', true, cat);
      expect(sorted.map((r) => r.displayMap).toList(), <String>[
        'Carentan',
        'Lake Balaton (Dawn)',
        'Sainte-Mere-Eglise (Night)',
        'Stalingrad',
      ]);
    });

    test('mode fallback wires into static_feed, steamRow, and parseSourceInfo without overriding explicit mode', () {
      const hllDef = GameDef(key: 'hellletloose', name: 'Hell Let Loose', family: 'goldsrc', steamApp: 686810);

      final feedNoMode = decodeFeedRow(hllDef, <String, Object?>{
        'a': '8.8.4.10:7777',
        'q': 27015,
        'n': 'HLL Skirmish',
        'm': 'Mortain_SKM_Overcast',
        'g': 'hlldir',
        'i': 686810,
      });
      expect(feedNoMode, isNotNull);
      expect(feedNoMode!.mode, 'Skirmish');

      final feedExplicitMode = decodeFeedRow(hllDef, <String, Object?>{
        'a': '8.8.4.11:7777',
        'n': 'HLL Warfare',
        'm': 'DEV_R_DAY_SKM',
        't': 'Warfare',
        'g': 'hlldir',
        'i': 686810,
      });
      expect(feedExplicitMode!.mode, 'Warfare');

      final apiRow = steamRow(hllDef, <String, Object?>{
        'addr': '8.8.4.12:27015',
        'gameport': 7777,
        'name': 'HLL Offensive',
        'map': 'CT_OffensiveUS',
        'gamedir': 'hlldir',
        'appid': 686810,
      }, '');
      expect(apiRow, isNotNull);
      expect(apiRow!.mode, 'Offensive');

      final a2s = parseSourceInfo(
        hllDef,
        _a2sInfoPacket(
          name: 'HLL Conquest',
          map: 'DEV_R_CON',
          folder: 'hlldir',
          desc: 'Hell Let Loose',
          appId: 686810,
        ),
        const Endpoint('8.8.4.13', 27015),
        25,
      );
      expect(a2s, isNotNull);
      expect(a2s!.mode, 'Conquest');
      expect(a2s.raw?['eac'], '1');
      expect(a2s.raw?['vac'], isNull);

      final cat = Rig.catalog;
      final hllCatalogDef = cat.byKey('hellletloose')!;
      final acLine = detailLines(cat, hllCatalogDef, LiveResult()..info = a2s).firstWhere((x) => x.$1 == 'Anticheat').$2;
      expect(acLine, 'Easy Anti-Cheat');

      final encoded = encodeFeedRow(a2s);
      expect(encoded?['s'], 1);
      final decoded = decodeFeedRow(hllCatalogDef, encoded);
      expect(decoded?.raw?['secure'], '1');
      expect(decoded?.raw?['vac'], isNull);
      expect(antiCheatOf(hllCatalogDef, info: decoded), 'Easy Anti-Cheat');
      expect(hllModeFromMap('Foy_Warfare'), 'Warfare');
    });
  });

  group('Players sort latency-ascending tie-breaker consistency', () {
    test('sortByRows, reverseSortedByRows, rowComparator, and compareRows agree on players ties', () {
      final cat = Rig.catalog;
      final rows = <ServerRow>[
        ServerRow(name: 'HighPing', game: 'Quake 3 Arena', players: '10 / 16', latency: '95', no: 1),
        ServerRow(name: 'Pending', game: 'Quake 3 Arena', players: '10 / 16', latency: '', online: true, no: 2),
        ServerRow(name: 'Silent', game: 'Quake 3 Arena', players: '10 / 16', latency: '', online: false, no: 3),
        ServerRow(name: 'LowPing', game: 'Quake 3 Arena', players: '10 / 16', latency: '18', no: 4),
        ServerRow(name: 'SameLowLater', game: 'Quake 3 Arena', players: '10 / 16', latency: '18', no: 5),
        ServerRow(name: 'FewerLow', game: 'Quake 3 Arena', players: '4 / 16', latency: '12', no: 6),
        ServerRow(name: 'FewerHigh', game: 'Quake 3 Arena', players: '4 / 16', latency: '80', no: 7),
      ];

      final desc = sortRows(rows, 'players', false, cat);
      expect(desc.map((r) => r.name).toList(), <String>[
        'LowPing',
        'SameLowLater',
        'HighPing',
        'Pending',
        'FewerLow',
        'FewerHigh',
        'Silent',
      ]);

      final asc = sortRows(rows, 'players', true, cat);
      expect(asc.map((r) => r.name).toList(), <String>[
        'FewerLow',
        'FewerHigh',
        'LowPing',
        'SameLowLater',
        'HighPing',
        'Pending',
        'Silent',
      ]);

      final flipped = reverseSortedByRows<ServerRow>(desc, (r) => r, 'players', cat);
      expect(flipped.map((r) => r.name).toList(), asc.map((r) => r.name).toList());

      final cmpDesc = rowComparator('players', false, cat);
      final byCmpDesc = List<ServerRow>.of(rows)..sort(cmpDesc);
      expect(byCmpDesc.map((r) => r.name).toList(), desc.map((r) => r.name).toList());

      final byCompareRowsDesc = List<ServerRow>.of(rows)..sort((a, b) => compareRows(a, b, 'players', false, cat));
      expect(byCompareRowsDesc.map((r) => r.name).toList(), desc.map((r) => r.name).toList());

      // Human-first order with bot-heavy rows agrees across all 4 sort paths.
      final mixed = <ServerRow>[
        ServerRow(name: 'AllBots', game: 'Hell Let Loose', players: '0 (40) / 100', latency: '10', bots: 40, botsByServer: true, no: 1),
        ServerRow(name: 'MixedHigh', game: 'Hell Let Loose', players: '20 (30) / 100', latency: '60', bots: 10, botsByServer: true, no: 2),
        ServerRow(name: 'MixedLow', game: 'Hell Let Loose', players: '20 (30) / 100', latency: '18', bots: 10, botsByServer: true, no: 3),
        ServerRow(name: 'HumansOnly', game: 'Hell Let Loose', players: '20 / 100', latency: '12', no: 4),
      ];
      final mDesc = sortRows(mixed, 'players', false, cat);
      expect(mDesc.map((r) => r.name).toList(), <String>['MixedLow', 'MixedHigh', 'HumansOnly', 'AllBots']);
      final mAsc = sortRows(mixed, 'players', true, cat);
      expect(mAsc.map((r) => r.name).toList(), <String>['AllBots', 'HumansOnly', 'MixedLow', 'MixedHigh']);
      expect(reverseSortedByRows<ServerRow>(mDesc, (r) => r, 'players', cat).map((r) => r.no).toList(), mAsc.map((r) => r.no).toList());
      expect((List<ServerRow>.of(mixed)..sort(rowComparator('players', false, cat))).map((r) => r.no).toList(), mDesc.map((r) => r.no).toList());
      expect((List<ServerRow>.of(mixed)..sort((a, b) => compareRows(a, b, 'players', false, cat))).map((r) => r.no).toList(), mDesc.map((r) => r.no).toList());
    });
  });
}
