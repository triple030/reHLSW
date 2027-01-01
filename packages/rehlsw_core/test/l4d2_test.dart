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
  required int players,
  required int maxPlayers,
  String version = '2.2.4.3',
  String keywords = '',
}) {
  final out = BytesBuilder()
    ..add(const [0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17])
    ..add(name.codeUnits)
    ..addByte(0)
    ..add(map.codeUnits)
    ..addByte(0)
    ..add(folder.codeUnits)
    ..addByte(0)
    ..add(desc.codeUnits)
    ..addByte(0)
    ..addByte(appId & 0xFF)
    ..addByte((appId >> 8) & 0xFF)
    ..addByte(players)
    ..addByte(maxPlayers)
    ..addByte(0) // bots
    ..addByte(0x64) // dedicated
    ..addByte(0x6C) // linux
    ..addByte(0) // visibility
    ..addByte(1) // vac
    ..add(version.codeUnits)
    ..addByte(0);
  if (keywords.isNotEmpty) {
    out
      ..addByte(0x20) // EDF keywords
      ..add(keywords.codeUnits)
      ..addByte(0);
  }
  return out.takeBytes();
}

Uint8List _a2sRulesPacket(Map<String, String> rules) {
  final out = BytesBuilder()
    ..add(const [0xFF, 0xFF, 0xFF, 0xFF, 0x45])
    ..addByte(rules.length & 0xFF)
    ..addByte((rules.length >> 8) & 0xFF);
  rules.forEach((k, v) {
    out
      ..add(k.codeUnits)
      ..addByte(0)
      ..add(v.codeUnits)
      ..addByte(0);
  });
  return out.takeBytes();
}

void main() {
  final l4d2Def = GameDef(
    key: 'left4dead2',
    name: 'Left 4 Dead 2',
    family: 'goldsrc',
    steamApp: 550,
    folders: const ['left4dead2'],
  );

  group('L4D2 campaigns, chapters, and VTF lookup', () {
    test('contains all 14 official campaigns and 57 chapters with valid ranges', () {
      expect(l4d2OfficialMaps.length, 57);
      final campaigns = <String>{};
      final byCampaign = <String, List<L4d2MapInfo>>{};
      for (final e in l4d2OfficialMaps.entries) {
        expect(e.key, e.value.map);
        expect(e.value.chapter, inInclusiveRange(1, e.value.total));
        expect(e.value.chapterTitle, isNotEmpty);
        expect(e.value.vtfName, isNotEmpty);
        campaigns.add(e.value.campaign);
        (byCampaign[e.value.campaignId] ??= <L4d2MapInfo>[]).add(e.value);
      }
      expect(campaigns.length, 14);
      expect(byCampaign.length, 14);
      for (final list in byCampaign.values) {
        final total = list.first.total;
        expect(list.length, total);
        expect(list.map((e) => e.chapter).toSet(), {for (var i = 1; i <= total; i++) i});
      }
    });

    test('formats labels and detail names cleanly for L4D2 and leaves other games unchanged', () {
      expect(l4d2MapLabel('c2m1_highway'), 'Dark Carnival 1/5');
      expect(l4d2MapLabel('C2M5_CONCERT.bsp'), 'Dark Carnival 5/5');
      expect(l4d2MapLabel('maps/c14m2_lighthouse'), 'The Last Stand 2/2');
      expect(l4d2MapLabel('custom_survival_map'), isNull);

      expect(displayMapName('Left 4 Dead 2', 'c2m1_highway'), 'Dark Carnival 1/5');
      expect(displayMapName('left4dead2', 'c8m1_apartment'), 'No Mercy 1/5');
      expect(displayMapName('Counter-Strike 1.6', 'c2m1_highway'), 'c2m1_highway');
      expect(detailMapName('Left 4 Dead 2', 'c2m1_highway'), 'Dark Carnival 1/5 (c2m1_highway)');
      expect(detailMapName('Left 4 Dead 2', 'custom_map'), 'custom_map');
      expect(detailMapName('Quake 3 Arena', 'c2m1_highway'), 'c2m1_highway');
    });

    test('returns ordered VTF candidates including c7 and c8 exceptions and campaign fallback', () {
      expect(l4d2VtfCandidates('c2m1_highway'), ['c2m1_highway', 'c2']);
      expect(l4d2VtfCandidates('c7m1_docks'), ['l4d_river01_docks', 'c7m1_docks', 'c7']);
      expect(l4d2VtfCandidates('c7m3_port'), ['l4d_river03_port', 'c7m3_port', 'c7']);
      expect(l4d2VtfCandidates('c8m1_apartment'), ['l4d_hospital01_apartment', 'c8m1_apartment', 'c8']);
      expect(l4d2VtfCandidates('c8m5_rooftop'), ['l4d_hospital05_rooftop', 'c8m5_rooftop', 'c8']);
      expect(l4d2VtfCandidates('c14m1_junkyard'), ['c14m1_junkyard', 'c14']);
      expect(l4d2VtfCandidates('c1m1_customarena'), ['c1m1_customarena', 'addon']);
      expect(l4d2VtfCandidates('custom_arena'), ['custom_arena', 'addon']);
    });
  });

  group('L4D2 mode extraction', () {
    test('maps canonical rules and keywords, supports official modes, and rejects non-mutation prefixes', () {
      expect(l4d2ModeFromRules('coop'), 'Coop');
      expect(l4d2ModeFromRules('versus'), 'Versus');
      expect(l4d2ModeFromRules('realism'), 'Realism');
      expect(l4d2ModeFromRules('survival'), 'Survival');
      expect(l4d2ModeFromRules('scavenge'), 'Scavenge');
      expect(l4d2ModeFromRules('teamversus'), 'Team Versus');
      expect(l4d2ModeFromRules('teamscavenge'), 'Team Scavenge');
      expect(l4d2ModeFromRules('mutation12'), 'Realism Versus');
      expect(l4d2ModeFromRules('teammutation12'), 'Team Realism Versus');
      expect(l4d2ModeFromRules('l4d1coop'), 'L4D1 Coop');
      expect(l4d2ModeFromRules('l4d1vs'), 'L4D1 Versus');
      expect(l4d2ModeFromRules('teaml4d1vs'), 'Team L4D1 Versus');
      expect(l4d2ModeFromRules('holdout'), 'Holdout');
      expect(l4d2ModeFromRules('dash'), 'Dash');
      expect(l4d2ModeFromRules('shootzones'), 'Shoot Zones');
      expect(l4d2ModeFromRules('tankrun'), 'Tank Run');
      expect(l4d2ModeFromRules('rocketdude'), 'RocketDude');
      expect(l4d2ModeFromRules('mutation4'), 'Hard Eight');
      expect(l4d2ModeFromRules('community5'), "Death's Door");
      expect(l4d2ModeFromRules('mutation6'), 'Mutation');
      expect(l4d2ModeFromRules('mutation99'), 'Mutation');
      expect(l4d2ModeFromRules('teammutation9'), 'Mutation');
      expect(l4d2ModeFromRules('teamcommunity2'), 'Mutation');
      expect(l4d2ModeFromRules('communityserver'), '');
      expect(l4d2ModeFromRules('mutation_custom'), '');
      expect(l4d2ModeFromRules('unknown_mode'), '');

      expect(l4d2ModeFromKeywords('secure,empty,coop,increased_maxplayers'), 'Coop');
      expect(l4d2ModeFromKeywords('versus,mutation12,secure'), 'Realism Versus');
      expect(l4d2ModeFromKeywords('coop,community2,empty'), 'Flu Season');
      expect(l4d2ModeFromKeywords('coop,communityserver,empty'), 'Coop');
      expect(l4d2ModeFromKeywords('empty,secure,increased_maxplayers,no-steam,community_mod'), '');
    });

    test('maps every official Valve numbered and community mutation and team variant, and round-trips canonical labels', () {
      const expected = <String, String>{
        'mutation1': 'Last Man on Earth',
        'mutation2': 'Headshot!',
        'mutation3': 'Bleed Out',
        'mutation4': 'Hard Eight',
        'mutation5': 'Four Swordsmen',
        'mutation7': 'Chainsaw Massacre',
        'mutation8': 'Iron Man',
        'mutation9': 'Last Gnome on Earth',
        'mutation10': 'Room for One',
        'mutation11': 'Healthpackalypse!',
        'mutation12': 'Realism Versus',
        'mutation13': 'Follow the Liter',
        'mutation14': 'Gib Fest',
        'mutation15': 'Versus Survival',
        'mutation16': 'Hunting Party',
        'mutation17': 'Lone Gunman',
        'mutation18': 'Bleed Out Versus',
        'mutation19': 'Taaannnk!!',
        'mutation20': 'Healing Gnome',
        'community1': 'Special Delivery',
        'community2': 'Flu Season',
        'community3': 'Riding My Survivor',
        'community4': 'Nightmare',
        'community5': "Death's Door",
        'community6': 'Confogl',
      };
      expect(l4d2OfficialMutations.length, expected.length);
      expect(l4d2OfficialMutations.containsKey('mutation6'), isFalse);
      for (final e in expected.entries) {
        expect(l4d2ModeFromRules(e.key), e.value, reason: e.key);
        expect(l4d2ModeFromKeywords('coop,${e.key},secure'), e.value, reason: 'keyword ${e.key}');
        expect(l4d2CanonicalMode(e.value), e.value, reason: 'round-trip ${e.value}');
      }
      expect(l4d2CanonicalMode('Taaannnkk!'), 'Taaannnk!!');

      const expectedTeam = <String, String>{
        'teammutation11': 'Team Healthpackalypse!',
        'teammutation12': 'Team Realism Versus',
        'teammutation13': 'Team Follow the Liter',
        'teammutation15': 'Team Versus Survival',
        'teammutation18': 'Team Bleed Out Versus',
        'teammutation19': 'Team Taaannnk!!',
        'teamcommunity3': 'Team Riding My Survivor',
        'teamcommunity6': 'Team Confogl',
      };
      for (final e in expectedTeam.entries) {
        expect(l4d2ModeFromRules(e.key), e.value, reason: e.key);
        expect(l4d2ModeFromKeywords('versus,${e.key},secure'), e.value, reason: 'keyword ${e.key}');
        expect(l4d2CanonicalMode(e.value), e.value, reason: 'round-trip ${e.value}');
      }
    });

    test('steamRow and decodeFeedRow canonicalize L4D2 mode while preserving unknown custom feed modes', () {
      final rec = steamRow(l4d2Def, {
        'addr': '155.133.244.76:27015',
        'name': 'Valve Left4Dead 2 Peru Server (srcds2014-lim1.381.1)',
        'map': 'c2m1_highway',
        'gamedir': 'left4dead2',
        'appid': 550,
        'players': 4,
        'max_players': 8,
        'gametype': 'versus,secure,empty',
      }, '');
      expect(rec, isNotNull);
      expect(rec!.mode, 'Versus');

      final feedRec = decodeFeedRow(l4d2Def, {
        'a': '155.133.244.76:27015',
        'n': 'Valve Left4Dead 2 Peru Server (srcds2014-lim1.381.1)',
        'm': 'c8m1_apartment',
        'g': 'left4dead2',
        'i': 550,
        'k': 'secure,mutation12',
      });
      expect(feedRec, isNotNull);
      expect(feedRec!.mode, 'Realism Versus');

      final feedRawToken = decodeFeedRow(l4d2Def, {
        'a': '155.133.244.76:27016',
        'n': 'Valve Left4Dead 2 Peru Server (srcds2014-lim1.381.2)',
        'm': 'c1m1_hotel',
        'g': 'left4dead2',
        'i': 550,
        't': 'tankrun',
      });
      expect(feedRawToken?.mode, 'Tank Run');

      final feedCustom = decodeFeedRow(l4d2Def, {
        'a': '155.133.244.76:27017',
        'n': 'Custom Confogl Server',
        'm': 'c1m1_hotel',
        'g': 'left4dead2',
        'i': 550,
        't': 'Confogl',
      });
      expect(feedCustom?.mode, 'Confogl');
    });

    test('live A2S derives L4D2 mode from keywords and falls back to mp_gamemode rule', () async {
      final r = Rig();
      final d = Rig.catalog.byKey('left4dead2')!;
      const host = '155.133.244.76';
      final ep = Endpoint(host, 27015);

      // Keywords in A2S_INFO
      final parsed = parseSourceInfo(
        d,
        _a2sInfoPacket(
          name: 'L4D2 Test',
          map: 'c2m1_highway',
          folder: 'left4dead2',
          desc: 'Left 4 Dead 2',
          appId: 550,
          players: 4,
          maxPlayers: 8,
          keywords: 'secure,scavenge',
        ),
        ep,
        20,
      );
      expect(parsed?.mode, 'Scavenge');

      // Empty keywords in A2S_INFO -> fallback to mp_gamemode from A2S_RULES
      const chal = [1, 2, 3, 4];
      const ff = [0xFF, 0xFF, 0xFF, 0xFF];
      final infoPkt = _a2sInfoPacket(
        name: 'L4D2 Rules Fallback',
        map: 'c5m1_waterfront',
        folder: 'left4dead2',
        desc: 'Left 4 Dead 2',
        appId: 550,
        players: 3,
        maxPlayers: 4,
      );
      final rulesPkt = _a2sRulesPacket({'mp_gamemode': 'realism'});
      r.fake.udpServer(host, 27015)
        ..onPrefix([...ff, 0x54], [infoPkt])
        ..onPrefix([...ff, 0x55, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x55, ...chal], [
          [...ff, 0x44, 0]
        ])
        ..onPrefix([...ff, 0x56, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x56, ...chal], [rulesPkt]);
      final live = await r.clock.run(() => r.q.live(d, host, 27015));
      expect(live.info?.mode, 'Realism');

      // Authoritative mp_gamemode rule overrides noisy keywords from A2S_INFO
      final infoNoisy = _a2sInfoPacket(
        name: 'L4D2 Rules Override',
        map: 'c5m1_waterfront',
        folder: 'left4dead2',
        desc: 'Left 4 Dead 2',
        appId: 550,
        players: 4,
        maxPlayers: 8,
        keywords: 'coop,secure',
      );
      final rulesVersus = _a2sRulesPacket({'mp_gamemode': 'versus'});
      r.fake.udpServer(host, 27016)
        ..onPrefix([...ff, 0x54], [infoNoisy])
        ..onPrefix([...ff, 0x55, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x55, ...chal], [
          [...ff, 0x44, 0]
        ])
        ..onPrefix([...ff, 0x56, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x56, ...chal], [rulesVersus]);
      final liveOverride = await r.clock.run(() => r.q.live(d, host, 27016));
      expect(liveOverride.info?.mode, 'Versus');

      // Named mutation keeps raw mp_gamemode visible in rules while mapping mode label
      final rulesMut = _a2sRulesPacket({'mp_gamemode': 'mutation4', 'z_difficulty': 'Impossible'});
      r.fake.udpServer(host, 27017)
        ..onPrefix([...ff, 0x54], [
          _a2sInfoPacket(
            name: 'Valve Left4Dead 2 Frankfurt Server (srcds1003-fra-dpkt.429.9)',
            map: 'c2m1_highway',
            folder: 'left4dead2',
            desc: 'Left 4 Dead 2',
            appId: 550,
            players: 2,
            maxPlayers: 4,
            keywords: 'coop,mutation4,secure',
          ),
        ])
        ..onPrefix([...ff, 0x55, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x55, ...chal], [
          [...ff, 0x44, 0]
        ])
        ..onPrefix([...ff, 0x56, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x56, ...chal], [rulesMut]);
      final liveMut = await r.clock.run(() => r.q.live(d, host, 27017));
      expect(liveMut.info?.mode, 'Hard Eight');
      expect(liveMut.rule('mp_gamemode'), 'mutation4');
      expect(liveMut.info?.raw?['z_difficulty'], 'Impossible');

      final linesMut = detailLines(Rig.catalog, d, liveMut);
      expect(linesMut, contains(('Difficulty', 'Expert')));
      expect(linesMut, contains(('Server', l4d2OfficialServerHint)));

      // Cached/baseline LiveResult with empty rules still maps stored wire z_difficulty cleanly.
      final cachedMut = LiveResult()..info = liveMut.info;
      expect(detailLines(Rig.catalog, d, cachedMut), contains(('Difficulty', 'Expert')));
    });

    test('normalizes explicit z_difficulty and never fabricates difficulty when absent', () async {
      expect(l4dDifficultyFromRules('Easy'), 'Easy');
      expect(l4dDifficultyFromRules('  easy  '), 'Easy');
      expect(l4dDifficultyFromRules('Normal'), 'Normal');
      expect(l4dDifficultyFromRules('Hard'), 'Advanced');
      expect(l4dDifficultyFromRules('Impossible'), 'Expert');
      expect(l4dDifficultyFromRules('IMPOSSIBLE'), 'Expert');
      expect(l4dDifficultyFromRules('Advanced'), 'Advanced');
      expect(l4dDifficultyFromRules('Expert'), 'Expert');
      expect(l4dDifficultyFromRules(''), '');
      expect(l4dDifficultyFromRules(null), '');
      expect(l4dDifficultyFromRules('Custom'), '');

      final r = Rig();
      final d = Rig.catalog.byKey('left4dead2')!;
      const host = '198.51.100.77';
      const chal = [5, 6, 7, 8];
      const ff = [0xFF, 0xFF, 0xFF, 0xFF];
      r.fake.udpServer(host, 27015)
        ..onPrefix([...ff, 0x54], [
          _a2sInfoPacket(
            name: 'Community L4D2 Server',
            map: 'c1m1_hotel',
            folder: 'left4dead2',
            desc: 'Left 4 Dead 2',
            appId: 550,
            players: 3,
            maxPlayers: 8,
            keywords: 'coop,secure',
          ),
        ])
        ..onPrefix([...ff, 0x55, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x55, ...chal], [
          [...ff, 0x44, 0]
        ])
        ..onPrefix([...ff, 0x56, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x56, ...chal], [_a2sRulesPacket({'mp_gamemode': 'coop'})]);
      final liveNoDiff = await r.clock.run(() => r.q.live(d, host, 27015));
      expect(liveNoDiff.info?.raw?.containsKey('z_difficulty') ?? false, isFalse);
      final linesNoDiff = detailLines(Rig.catalog, d, liveNoDiff);
      expect(linesNoDiff.where((x) => x.$1 == 'Difficulty'), isEmpty);
      expect(linesNoDiff.where((x) => x.$1 == 'Server'), isEmpty);

      // L4D1 live query with z_difficulty Hard stores wire 'Hard' and maps to Advanced in live and cached details.
      final d1 = Rig.catalog.byKey('left4dead')!;
      r.fake.udpServer(host, 27018)
        ..onPrefix([...ff, 0x54], [
          _a2sInfoPacket(
            name: 'L4D1 Hard Coop',
            map: 'l4d_hospital01_apartment',
            folder: 'left4dead',
            desc: 'Left 4 Dead',
            appId: 500,
            players: 2,
            maxPlayers: 4,
            keywords: 'coop',
          ),
        ])
        ..onPrefix([...ff, 0x55, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x55, ...chal], [
          [...ff, 0x44, 0]
        ])
        ..onPrefix([...ff, 0x56, ...ff], [
          [...ff, 0x41, ...chal]
        ])
        ..onPrefix([...ff, 0x56, ...chal], [_a2sRulesPacket({'z_difficulty': 'Hard'})]);
      final l4d1Live = await r.clock.run(() => r.q.live(d1, host, 27018));
      expect(l4d1Live.info?.raw?['z_difficulty'], 'Hard');
      expect(detailLines(Rig.catalog, d1, l4d1Live), contains(('Difficulty', 'Advanced')));
      expect(detailLines(Rig.catalog, d1, LiveResult()..info = l4d1Live.info), contains(('Difficulty', 'Advanced')));

      // Official Valve L4D2 server on future partner cluster IP gets hint, spoofed IP does not
      final clusterLive = LiveResult()
        ..info = const ServerRecord(
          name: 'Valve Left4Dead 2 Warsaw Server (srcds2001-waw1.10.2)',
          game: 'Left 4 Dead 2',
          players: 4,
          max: 8,
          map: 'c2m1_highway',
          pingMs: 25,
          host: '198.51.100.42',
          port: 27015,
          folder: 'left4dead2',
          appId: 550,
        );
      expect(
        detailLines(Rig.catalog, d, clusterLive, valveIpClusterCount: 0).where((x) => x.$1 == 'Server'),
        isEmpty,
      );
      expect(
        detailLines(Rig.catalog, d, clusterLive, valveIpClusterCount: l4d2ValveClusterMinCount),
        contains(('Server', l4d2OfficialServerHint)),
      );
    });
  });

  group('L4D2 Official Valve servers filter and row search', () {
    test('recognizes official Valve names including short/paren/non-ASCII regions and 63-byte truncation, rejects spoofs', () {
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 Frankfurt Server (srcds1003-fra-dpkt.429.9)'), isTrue);
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 Falkenstein Server (srcds1005-fsn-hetz.421.10'), isTrue);
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 US SouthWest Server (srcds2001-lax2.389.58)'), isTrue);
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 UK Server (srcds1)'), isTrue);
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 Tokyo (PW) Server (srcds1001-tyo1.1.1)'), isTrue);
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 S\u00e3o Paulo Server (srcds1001-gru1.1.1)'), isTrue);

      // Missing closing ')' when not near 63-byte wire truncation limit
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 Peru Server (srcds123'), isFalse);
      expect(isL4d2OfficialValveName('Valve Left4Dead 2 East Server'), isFalse);
      expect(isL4d2OfficialValveName('Valve L4D2 US West Server'), isFalse);
      expect(isL4d2OfficialValveName('Community Modded L4D2 Server'), isFalse);
    });

    test('matches Valve AS32590 and Hetzner/DataPacket partner /24s and enforces strict official checks', () {
      expect(isValveOfficialIp('155.133.244.76'), isTrue);
      expect(isValveOfficialIp('::ffff:155.133.244.76'), isTrue);
      expect(isValveOfficialIp('162.254.192.132'), isTrue);
      expect(isValveOfficialIp('153.254.86.10'), isTrue);
      expect(isValveOfficialIp('143.137.146.5'), isTrue);
      expect(isValveOfficialIp('209.197.25.1'), isTrue);
      expect(isValveOfficialIp('209.197.29.2'), isTrue);
      expect(isValveOfficialIp('193.111.198.7'), isTrue);
      expect(isValveOfficialIp('138.199.142.210'), isTrue);
      expect(isValveOfficialIp('157.180.58.213'), isTrue);
      expect(isValveOfficialIp('65.109.72.55'), isTrue);
      expect(isValveOfficialIp('89.222.108.169'), isTrue);
      expect(isValveOfficialIp('31.56.117.223'), isFalse);
      expect(isValveOfficialIp('192.168.1.1'), isFalse);

      // Official on known Valve IP
      expect(
        isL4d2OfficialServer(
          name: 'Valve Left4Dead 2 Falkenstein Server (srcds1005-fsn-hetz.421.10',
          host: '138.199.142.210',
          maxPlayers: 4,
          answered: true,
        ),
        isTrue,
      );
      // Reject maxPlayers 0 on answered rows
      expect(
        isL4d2OfficialServer(
          name: 'Valve Left4Dead 2 Falkenstein Server (srcds1005-fsn-hetz.421.10',
          host: '138.199.142.210',
          maxPlayers: 0,
          answered: true,
        ),
        isFalse,
      );
      // Official on future partner IP with >= 16 cluster instances
      expect(
        isL4d2OfficialServer(
          name: 'Valve Left4Dead 2 Warsaw Server (srcds2001-waw1.10.2)',
          host: '198.51.100.42',
          maxPlayers: 8,
          answered: true,
          valveIpClusterCount: 16,
        ),
        isTrue,
      );
      // Spoof on random IP with low cluster count
      expect(
        isL4d2OfficialServer(
          name: 'Valve Left4Dead 2 EU West Server (srcds402-fra2.274.325)',
          host: '31.56.117.223',
          maxPlayers: 4,
          answered: true,
          valveIpClusterCount: 1,
        ),
        isFalse,
      );
      // Reject non-Valve max players (e.g. 12-slot modded server)
      expect(
        isL4d2OfficialServer(
          name: 'Valve Left4Dead 2 Frankfurt Server (srcds1003-fra-dpkt.429.9)',
          host: '89.222.108.169',
          maxPlayers: 12,
          answered: true,
        ),
        isFalse,
      );
    });

    test('ServerRow displayMap, search haystack (chapter/finale), natural map sort, and noBots skip work together', () {
      final cat = Rig.catalog;
      final official = ServerRow(
        name: 'Valve Left4Dead 2 Falkenstein Server (srcds1005-fsn-hetz.421.10',
        game: 'Left 4 Dead 2',
        players: '3 / 4',
        map: 'c2m1_highway',
        host: '138.199.142.210',
        port: 27015,
        folder: 'left4dead2',
        bots: 1,
      );
      final finaleRow = ServerRow(
        name: 'Valve Left4Dead 2 Frankfurt Server (srcds1003-fra-dpkt.429.9)',
        game: 'Left 4 Dead 2',
        players: '4 / 4',
        map: 'c2m5_concert',
        host: '89.222.108.169',
        port: 27016,
        folder: 'left4dead2',
      );
      final community = ServerRow(
        name: 'Community 10v10 Server',
        game: 'Left 4 Dead 2',
        players: '12 / 20',
        map: 'c1m1_hotel',
        host: '198.51.100.99',
        port: 27015,
        folder: 'left4dead2',
      );

      expect(official.isL4d2Row, isTrue);
      expect(official.displayMap, 'Dark Carnival 1/5');
      expect(official.mapFold, sortFold('Dark Carnival 1/5'));

      for (final q in const ['c2m1', 'highway', 'dark carnival', '1/5']) {
        final f = ServerFilter()..map = q;
        expect(f.match(official, cat), isTrue, reason: 'query "$q" should match official row');
        expect(f.match(community, cat), isFalse, reason: 'query "$q" should not match hotel row');
      }
      for (final q in const ['chapter 1', 'ch1']) {
        final f = ServerFilter()..map = q;
        expect(f.match(official, cat), isTrue, reason: 'query "$q" should match chapter 1 row');
        expect(f.match(finaleRow, cat), isFalse, reason: 'query "$q" should not match chapter 5 row');
      }
      final fFinale = ServerFilter()..map = 'finale';
      expect(fFinale.match(finaleRow, cat), isTrue);
      expect(fFinale.match(official, cat), isFalse);

      // noBots does not ambush L4D2 lobbies with AI survivor bots
      final fNoBots = ServerFilter()..noBots = true;
      expect(fNoBots.match(official, cat), isTrue);

      // Natural sort on map column orders chapter 2 before chapter 10
      final r2 = ServerRow(name: 'A', game: 'Counter-Strike 1.6', map: 'de_map2', no: 0);
      final r10 = ServerRow(name: 'B', game: 'Counter-Strike 1.6', map: 'de_map10', no: 1);
      final sorted = sortRows([r10, r2], 'map', true, cat);
      expect(sorted.map((r) => r.map).toList(), ['de_map2', 'de_map10']);

      final fOff = ServerFilter()..l4d2OfficialOnly = true;
      expect(fOff.narrowing, isTrue);
      expect(fOff.match(official, cat), isTrue);
      expect(fOff.match(community, cat), isFalse);
    });
  });

  group('L4D1 campaign maps and Steam Workshop prefix stripping', () {
    test('detects L4D1 by game title, key, folder, and Steam AppID 500', () {
      expect(isL4d1GameName('Left 4 Dead'), isTrue);
      expect(isL4d1GameName('left4dead'), isTrue);
      expect(isL4d1GameName('Left 4 Dead 2'), isFalse);
      expect(isL4d1Server(appId: 500), isTrue);
      expect(isL4d1Server(folder: 'left4dead'), isTrue);
      expect(isL4d1Server(game: 'Left 4 Dead'), isTrue);
      expect(isL4d1Server(game: 'Left 4 Dead 2', folder: 'left4dead2', appId: 550), isFalse);
    });

    test('maps all 26 official L4D1 maps and l4d_vs_* variants to readable labels', () {
      expect(l4d1OfficialMaps.length, 26);
      expect(l4d1MapLabel('l4d_hospital01_apartment'), 'No Mercy 1/5');
      expect(l4d1MapLabel('l4d_hospital05_rooftop'), 'No Mercy 5/5');
      expect(l4d1MapLabel('l4d_vs_hospital01_apartment'), 'No Mercy 1/5');
      expect(l4d1MapLabel('l4d_vs_hospital05_rooftop'), 'No Mercy 5/5');
      expect(l4d1MapLabel('l4d_garage01_alleys'), 'Crash Course 1/2');
      expect(l4d1MapLabel('l4d_garage02_lots'), 'Crash Course 2/2');
      expect(l4d1MapLabel('l4d_smalltown01_caves'), 'Death Toll 1/5');
      expect(l4d1MapLabel('l4d_vs_smalltown05_houseboat'), 'Death Toll 5/5');
      expect(l4d1MapLabel('l4d_airport01_greenhouse'), 'Dead Air 1/5');
      expect(l4d1MapLabel('l4d_vs_airport05_runway'), 'Dead Air 5/5');
      expect(l4d1MapLabel('l4d_farm01_hilltop'), 'Blood Harvest 1/5');
      expect(l4d1MapLabel('l4d_vs_farm05_cornfield'), 'Blood Harvest 5/5');
      expect(l4d1MapLabel('l4d_river01_docks'), 'The Sacrifice 1/3');
      expect(l4d1MapLabel('l4d_river02_barge'), 'The Sacrifice 2/3');
      expect(l4d1MapLabel('l4d_river03_port'), 'The Sacrifice 3/3');
      expect(l4d1MapLabel('l4d_sv_lighthouse'), 'The Last Stand');
      expect(l4d1MapLabel('custom_l4d1_map'), isNull);

      expect(displayMapName('Left 4 Dead', 'l4d_vs_hospital03_sewers'), 'No Mercy 3/5');
      expect(detailMapName('Left 4 Dead', 'l4d_vs_hospital03_sewers'), 'No Mercy 3/5 (l4d_vs_hospital03_sewers)');
      expect(displayMapName('Counter-Strike 1.6', 'l4d_hospital01_apartment'), 'l4d_hospital01_apartment');
    });

    test('stripWorkshopPrefix strips workshop/<id>/ for display while detailMapName keeps raw map', () {
      expect(stripWorkshopPrefix('workshop/123456789/de_dust2'), 'de_dust2');
      expect(stripWorkshopPrefix('workshop/42/maps/my_map'), 'maps/my_map');
      expect(stripWorkshopPrefix('workshop/999/'), 'workshop/999/');
      expect(stripWorkshopPrefix('de_dust2'), 'de_dust2');
      expect(stripWorkshopPrefix(''), '');

      expect(displayMapName('Counter-Strike: Global Offensive', 'workshop/243702660/aim_botz'), 'aim_botz');
      expect(detailMapName('Counter-Strike: Global Offensive', 'workshop/243702660/aim_botz'), 'workshop/243702660/aim_botz');
      expect(displayMapName('Left 4 Dead 2', 'workshop/77777/my_custom_m1'), 'my_custom_m1');
      expect(detailMapName('Left 4 Dead 2', 'workshop/77777/my_custom_m1'), 'workshop/77777/my_custom_m1');

      final cat = Rig.catalog;
      final l4d1Row = ServerRow(name: 'L4D1 Pub', game: 'Left 4 Dead', map: 'l4d_vs_farm03_bridge', folder: 'left4dead');
      expect(l4d1Row.isL4d1Row, isTrue);
      expect(l4d1Row.displayMap, 'Blood Harvest 3/5');
      expect((ServerFilter()..map = 'blood harvest').match(l4d1Row, cat), isTrue);
      expect((ServerFilter()..map = 'l4d_vs_farm03').match(l4d1Row, cat), isTrue);

      final wsRow = ServerRow(name: 'CSGO WS', game: 'Counter-Strike: Global Offensive', map: 'workshop/243702660/aim_botz');
      expect(wsRow.displayMap, 'aim_botz');
      expect(wsRow.map, 'workshop/243702660/aim_botz');
    });

    test('normalizes Chinese localized L4D2 official campaign names and resolves chapter stage', () {
      final l4d1Def = Rig.catalog.byKey('left4dead')!;
      final l4d2DefCat = Rig.catalog.byKey('left4dead2')!;
      final csDef = Rig.catalog.byKey('counterstrike16')!;

      // Dead Center 1:Hotel, Dead Center 4:Atrium, Dark Carnival 1:Highway, No Mercy 5:Rooftop, The Last Stand 2
      const dc1 = '\u6b7b\u4ea1\u4e2d\u5fc3 1:\u65c5\u9986';
      const dc4 = '\u6b7b\u4ea1\u4e2d\u5fc3 4:\u4e2d\u5ead';
      const dark1 = '\u9ed1\u8272\u72c2\u6b22\u8282 1:\u9ad8\u901f\u516c\u8def';
      const nm5 = '\u6beb\u4e0d\u7559\u60c5 5:\u5c4b\u9876';
      const tls2 = '\u4e34\u6b7b\u4e00\u640f 2:\u706f\u5854';
      const dcOutOfRange = '\u6b7b\u4ea1\u4e2d\u5fc3 5:\u65e0\u6548';

      expect(l4d2MapLabel(dc1), 'Dead Center 1/4');
      expect(l4d2MapLabel(dc4), 'Dead Center 4/4');
      expect(l4d2MapLabel(dark1), 'Dark Carnival 1/5');
      expect(l4d2MapLabel(nm5), 'No Mercy 5/5');
      expect(l4d2MapLabel(tls2), 'The Last Stand 2/2');
      expect(l4d2MapLabel(dcOutOfRange), isNull);

      expect(displayMapName('Left 4 Dead 2', dc1), 'Dead Center 1/4');
      expect(detailMapName('Left 4 Dead 2', dc4), 'Dead Center 4/4 ($dc4)');
      expect(l4d2VtfCandidates(dc1), ['c1m1_hotel', 'c1']);

      expect(l4dChapterStage(l4d2DefCat, 'c1m1_hotel'), 'start');
      expect(l4dChapterStage(l4d2DefCat, 'c1m2_streets'), '');
      expect(l4dChapterStage(l4d2DefCat, 'c1m4_atrium'), 'finale');
      expect(l4dChapterStage(l4d2DefCat, dc1), 'start');
      expect(l4dChapterStage(l4d2DefCat, dc4), 'finale');
      expect(l4dChapterStage(l4d1Def, 'l4d_hospital01_apartment'), 'start');
      expect(l4dChapterStage(l4d1Def, 'l4d_vs_hospital05_rooftop'), 'finale');
      expect(l4dChapterStage(l4d1Def, 'l4d_hospital03_sewers'), '');
      expect(l4dChapterStage(l4d1Def, 'l4d_sv_lighthouse'), '');
      expect(l4dChapterStage(null, 'l4d_hospital01_apartment'), 'start');
      expect(l4dChapterStage(null, dc4), 'finale');
      expect(l4dChapterStage(csDef, 'c1m1_hotel'), '');

      // Crash Course 1/2 (slash must not strip campaign prefix) and Dark Carnival [Highway] (chapter title without digit).
      const cc1 = '\u5760\u673a\u9669\u9014 1/2';
      const cc2 = '\u5760\u673a\u9669\u9014 2/2';
      const ccBare = '\u5760\u673a\u9669\u9014';
      const dcHighway = '\u9ed1\u8272\u72c2\u6b22\u8282 [\u9ad8\u901f\u516c\u8def]';
      const dcBare = '\u9ed1\u8272\u72c2\u6b22\u8282';
      expect(l4d2MapLabel(cc1), 'Crash Course 1/2');
      expect(l4d2MapLabel(cc2), 'Crash Course 2/2');
      expect(l4d2MapLabel(ccBare), 'Crash Course');
      expect(l4d2MapLabel(dcHighway), 'Dark Carnival 1/5');
      expect(l4d2MapLabel(dcBare), 'Dark Carnival');
      expect(displayMapName('Left 4 Dead 2', cc1), 'Crash Course 1/2');
      expect(displayMapName('Left 4 Dead 2', dcHighway), 'Dark Carnival 1/5');
      expect(l4d2VtfCandidates(cc1), ['c9m1_alleys', 'c9']);
      expect(l4d2VtfCandidates(dcHighway), ['c2m1_highway', 'c2']);

      // Feed decoder drops Chinese ad spam in L4D2 mode while keeping canonical keywords.
      final feedAd = decodeFeedRow(l4d2Def, {
        'a': '155.133.244.76:27018',
        'n': 'CN Server',
        'm': 'c1m1_hotel',
        'g': 'left4dead2',
        'i': 550,
        't': 'AAA\u59dc\u4e1d\u513f\u6279\u53d1',
      });
      expect(feedAd?.mode, '');
    });

    test('CS bare Workshop paths, CS2 <empty>, and Project Zomboid map paths share display helper', () {
      final cat = Rig.catalog;

      expect(stripWorkshopPrefix('/3855240508/de_mirage_fps_prost'), '/3855240508/de_mirage_fps_prost');
      expect(stripWorkshopPrefix('/3855240508/de_mirage_fps_prost', allowBareSlashId: true), 'de_mirage_fps_prost');
      expect(stripWorkshopPrefix('/999/', allowBareSlashId: true), '/999/');

      expect(displayMapName('Counter-Strike: Global Offensive', '/3855240508/de_mirage_fps_prost'), 'de_mirage_fps_prost');
      expect(displayMapName('counterstrike_go', '/3855240508/de_mirage_fps_prost'), 'de_mirage_fps_prost');
      expect(displayMapName('Counter-Strike 2', '/12345/de_cache'), 'de_cache');
      expect(displayMapName('counterstrike2', '/12345/de_cache'), 'de_cache');
      expect(displayMapName('Quake 3 Arena', '/123/foo'), '/123/foo');
      expect(displayMapName('Left 4 Dead 2', '/123/foo'), '/123/foo');

      expect(displayMapName('Counter-Strike 2', '<empty>'), '');
      expect(displayMapName('Counter-Strike 2', ' <EMPTY> '), '');
      expect(displayMapName('Valheim', 'Asgard '), 'Asgard');
      expect(displayMapName('Valheim', '  PARADOX | CLASSIC+ | PVE | PVP '), 'PARADOX | CLASSIC+ | PVE | PVP');
      expect(displayMapName('Valheim', '   '), '');
      expect(displayMapName('Counter-Strike 2', ' workshop/12345/de_dust2 '), 'de_dust2');
      final cs2Empty = ServerRow(name: 'CS2 Idle', game: 'Counter-Strike 2', map: '<empty>', folder: 'csgo');
      expect(cs2Empty.displayMap, '');
      expect(cs2Empty.map, '<empty>');
      expect(detailMapName('Counter-Strike 2', '<empty>'), '');
      expect(detailMapName('Counter-Strike 2', ' <EMPTY> '), '');
      expect(detailMapName('OpenRA: Red Alert', 'd7b94438'), '');
      expect(detailMapName('OpenRA: Combined Arms', '53ff4313'), '');
      expect(detailMapName('OpenHV', '101e1448'), '');
      expect(detailMapName('OpenRA: Red Alert', 'Ore Lord'), 'Ore Lord');

      final csgoBare = ServerRow(
        name: 'CSGO Bare WS',
        game: 'Counter-Strike: Global Offensive',
        map: '/3855240508/de_mirage_fps_prost',
        folder: 'csgo',
      );
      expect(csgoBare.displayMap, 'de_mirage_fps_prost');
      expect(csgoBare.map, '/3855240508/de_mirage_fps_prost');

      expect(cleanProjectZomboidMap('Muldraugh, KY;media/maps/West P'), 'Muldraugh, KY');
      expect(cleanProjectZomboidMap(r'vehicle_interior_arcadia75;\Mul'), 'vehicle_interior_arcadia75');
      expect(cleanProjectZomboidMap(r';media\maps\West Point'), 'West Point');
      expect(cleanProjectZomboidMap('/media/maps/Riverside, KY'), 'Riverside, KY');
      expect(cleanProjectZomboidMap(r';media\maps\'), '');
      expect(displayMapName('Project Zomboid', 'Muldraugh, KY;media/maps/West P'), 'Muldraugh, KY');
      expect(detailMapName('Project Zomboid', 'Muldraugh, KY;media/maps/West P'), 'Muldraugh, KY');
      expect(detailMapName('Project Zomboid', 'Schniedelville MP;Schniedelvill'), 'Schniedelville MP');
      expect(detailMapName('Project Zomboid', 'Willowbrook Bastion!;SafeZone, '), 'Willowbrook Bastion!');
      expect(detailMapName('projectzomboid', r';media\maps\West Point'), 'West Point');
      expect(detailMapName('Project Zomboid', r';media\maps\'), r';media\maps\');

      final pzRow = ServerRow(
        name: 'PZ Coop',
        game: 'Project Zomboid',
        map: 'Muldraugh, KY;media/maps/West P',
        folder: 'zomboid',
      );
      expect(pzRow.isProjectZomboidRow, isTrue);
      expect(pzRow.displayMap, 'Muldraugh, KY');
      expect((ServerFilter()..map = 'muldraugh').match(pzRow, cat), isTrue);
      expect((ServerFilter()..map = 'west p').match(pzRow, cat), isTrue);
      expect((ServerFilter()..map = 'media/maps').match(pzRow, cat), isTrue);

      // Valheim suppresses map equal to server name or Steam's 31-byte UTF-8 truncated prefix, keeping distinct worlds.
      expect(isValheimDuplicateMapName('Nordic Realm [PvE]', 'Nordic Realm [PvE]'), isTrue);
      expect(
        isValheimDuplicateMapName(
          'AlphaRealm (example.org/join123',
          'AlphaRealm (example.org/join12345)',
        ),
        isTrue,
      );
      expect(
        isValheimDuplicateMapName(
          'BetaRealm.net | Valheim RPG |  ',
          'BetaRealm.net | Valheim RPG |  PvE & PvP',
        ),
        isTrue,
      );
      expect(isValheimDuplicateMapName('Valheim', 'Valheim EU'), isFalse);
      expect(isValheimDuplicateMapName('Midgard', 'Midgard Adventures'), isFalse);
      expect(isValheimDuplicateMapName('Midgard', 'Midgard Adventures Dedicated 24/7 World'), isFalse);
      expect(isValheimDuplicateMapName('Asgard', 'Nordic Server'), isFalse);
      // Multibyte UTF-8 boundary (10 x 3-byte CJK chars = 30 bytes; 11th pushes over 31 bytes)
      // and 30 ASCII bytes + split 2-byte UTF-8 decoded through legacyText fallback (0xC3 -> U+00C3).
      final cjkPrefix = '\u4E2D' * 10;
      final cjkFull = '\u4E2D' * 12;
      expect(isValheimDuplicateMapName(cjkPrefix, cjkFull), isTrue);
      expect(isValheimDuplicateMapName('$cjkPrefix\uFFFD', cjkFull), isTrue);
      expect(
        isValheimDuplicateMapName(
          'Nordic Server Alpha Beta 12345\u00C3',
          'Nordic Server Alpha Beta 12345\u00E4',
        ),
        isTrue,
      );
      expect(
        detailMapName('', 'AlphaRealm (example.org/join123', folder: 'valheim', name: 'AlphaRealm (example.org/join12345)'),
        '',
      );

      expect(displayMapName('Valheim', 'AlphaRealm (example.org/join123', name: 'AlphaRealm (example.org/join12345)'), '');
      expect(detailMapName('Valheim', 'AlphaRealm (example.org/join123', name: 'AlphaRealm (example.org/join12345)'), '');
      expect(displayMapName('Valheim', 'Valheim', name: 'Valheim EU'), 'Valheim');
      expect(detailMapName('Valheim', 'Asgard', name: 'Nordic Server'), 'Asgard');
      expect(displayMapName('Counter-Strike 2', 'de_dust2', name: 'de_dust2'), 'de_dust2');

      final valheimDupRow = ServerRow(
        name: 'AlphaRealm (example.org/join12345)',
        game: 'Valheim',
        map: 'AlphaRealm (example.org/join123',
        folder: 'valheim',
      );
      expect(valheimDupRow.isValheimRow, isTrue);
      expect(valheimDupRow.displayMap, '');
      expect((ServerFilter()..map = 'alpharealm').match(valheimDupRow, cat), isFalse);

      final valheimDistinctRow = ServerRow(
        name: 'Valheim EU',
        game: 'Valheim',
        map: 'Valheim',
        folder: 'valheim',
      );
      expect(valheimDistinctRow.displayMap, 'Valheim');
      expect((ServerFilter()..map = 'valheim').match(valheimDistinctRow, cat), isTrue);
    });
  });
}
