/// Unit tests for live-log chat parsing, MatchLog damage tracking, tab completion, and secret command filtering.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  group('rcon_chat', () {
    test('parses say, say_team, dead, Server say, Console say, and @ admin alerts', () {
      final say = parseRconChatLine('L 11/24/2026 - 20:01:05: "Alice<2><STEAM_0:1:55><CT>" say "hello team"')!;
      expect(say.timestamp, '20:01:05');
      expect(say.sender, 'Alice');
      expect(say.steamId, 'STEAM_0:1:55');
      expect(say.team, 'CT');
      expect(say.isTeamChat, isFalse);
      expect(say.isAdminAlert, isFalse);
      expect(say.format(), '[20:01:05] Alice: hello team');

      final adminTeam = parseRconChatLine('L 11/24/2026 - 20:01:10: "Bob<3><[U:1:99]><TERRORIST>" say_team "@cheater on B" (dead)')!;
      expect(adminTeam.isTeamChat, isTrue);
      expect(adminTeam.isAdminAlert, isTrue);
      expect(adminTeam.isDead, isTrue);
      expect(adminTeam.format(), '[20:01:10] [ADMIN] [DEAD] [T] Bob: @cheater on B');

      final srv = parseRconChatLine('L 11/24/2026 - 20:02:00: Server say "Live on 3"')!;
      expect(srv.isServer, isTrue);
      expect(srv.format(), '[20:02:00] [SERVER] Live on 3');

      final console = parseRconChatLine('L 11/24/2026 - 20:02:05: "Console<0><Console><Console>" say "restarting"')!;
      expect(console.isServer, isTrue);
      expect(console.sender, 'Console');

      // Tricky name containing quotes and brackets still parses accurately.
      final tricky = parseRconChatLine('L 11/24/2026 - 20:03:00: "A" <x><4><STEAM_0:0:9><CT>" say "gg"')!;
      expect(tricky.sender, 'A" <x>');
      expect(tricky.text, 'gg');

      // Non-chat lines return null.
      expect(parseRconChatLine('L 11/24/2026 - 20:03:05: World triggered "Round_Start"'), isNull);
    });
  });

  group('rcon_matches damage tracking', () {
    test('accumulates damage, armorDamage, and hits from attacked lines without breaking non-attacked JSON', () {
      final log = MatchLog()
        ..feed('L 11/24/2026 - 20:00:00: Started map "de_dust2" (CRC "1")')
        ..feed('L 11/24/2026 - 20:00:05: "A<1><STEAM_0:0:1><CT>" [10 20 30] attacked "B<2><STEAM_0:0:2><TERRORIST>" [40 50 60] with "ak47" (damage "27") (damage_armor "4") (health "73") (armor "96") (hitgroup "chest")')
        ..feed('L 11/24/2026 - 20:00:06: "A<1><STEAM_0:0:1><CT>" attacked "C<3><STEAM_0:0:3><CT>" with "ak47" (damage "15") (damage_armor "2") (health "85") (armor "98") (hitgroup "stomach")')
        ..feed('L 11/24/2026 - 20:00:07: "A<1><STEAM_0:0:1><CT>" killed "B<2><STEAM_0:0:2><TERRORIST>" with "ak47"');

      final a = log.current!.players.firstWhere((p) => p.name == 'A');
      final b = log.current!.players.firstWhere((p) => p.name == 'B');
      expect(a.damage, 27, reason: 'friendly fire damage is not counted as enemy damage');
      expect(a.armorDamage, 4);
      expect(a.hits, 1);
      expect(b.toJson().containsKey('Damage'), isFalse, reason: 'zero damage omitted for golden JSON compatibility');

      final roundTrip = GameMatch.fromJson(log.current!.toJson())!;
      final aRt = roundTrip.players.firstWhere((p) => p.name == 'A');
      expect(aRt.damage, 27);
      expect(aRt.armorDamage, 4);
      expect(aRt.hits, 1);
    });
  });

  group('rcon_complete and secret filtering', () {
    test('filters secret commands from persistent history and caps at 200 entries', () {
      for (final secret in [
        'rcon_password mypass',
        'sv_password clan',
        'g_password secret',
        'tv_password gotvpw',
        'sv_privatepassword vip',
        'sv_privatePassword vip',
        'vars.gamePassword "match"',
        'refereePassword refpw',
        'rcon hunter2 status',
        'say hi; rcon hunter2 status',
        'logaddress_add_http "http://1.2.3.4:5555/log/0123456789abcdef0123456789abcdef/srv"',
        'logaddress_del_http "http://1.2.3.4:5555/log/0123456789abcdef0123456789abcdef/srv"',
        'sv_setsteamaccount ABCDEF1234',
        'sv_rcon_banpenalty 5',
        'admin.password pw',
        'passwd 123',
        'login admin pass',
        'set token xyz',
      ]) {
        expect(isSecretRconCommand(secret), isTrue, reason: secret);
      }
      expect(isSecretRconCommand('say supersecret', currentPassword: 'supersecret'), isTrue);
      for (final safe in ['status', 'maps *', 'changelevel de_dust2', 'kick #4', 'mp_timelimit 30', 'say pass the bomb']) {
        expect(isSecretRconCommand(safe), isFalse, reason: safe);
      }

      // RconConsole masks chained secrets, HTTP log tokens, and HLDS live-log RCON lines,
      // and never returns masked `****` commands via arrow-up history.
      expect(RconConsole.shown('say hi; rcon_password leaked', 'pw'), 'say hi; rcon_password ****');
      expect(RconConsole.shown('tv_password secret', 'pw'), 'tv_password ****');
      expect(
        RconConsole.shown('logaddress_add_http "http://1.2.3.4:8080/log/0123456789abcdef0123456789abcdef/srv"', 'pw'),
        'logaddress_add_http "http://1.2.3.4:8080/log/****/srv"',
      );
      expect(
        RconConsole.redactLogLine('L 12/23/2026 - 10:00:00: Rcon: "rcon 12345 "mySecretPw" status" from "1.2.3.4"', 'mySecretPw'),
        'L 12/23/2026 - 10:00:00: Rcon: "rcon 12345 "****" status" from "1.2.3.4"',
      );
      final cons = RconConsole()
        ..typed('status', 'pw')
        ..typed('sv_password clanpw', 'pw')
        ..typed('vars.gamePassword "secret"', 'pw');
      expect(cons.up(), 'status');
      expect(cons.history, ['status']);

      final hist = RconCommandHistory();
      expect(hist.record('rcon_password topsecret'), isFalse);
      for (var i = 0; i < 250; i++) {
        expect(hist.record('say msg $i'), isTrue);
      }
      expect(hist.entries.length, 200);
      expect(hist.entries.first, 'say msg 50');
      expect(hist.entries.last, 'say msg 249');

      final restored = RconCommandHistory.fromJsonString(hist.toJsonString());
      expect(restored.entries.length, 200);
      expect(restored.entries.last, 'say msg 249');
    });

    test('computes longest common prefix across built-ins, server cvarlist, history, and maps', () {
      final serverCmds = parseServerCompleteOutput('''
cvar list
--------------
mp_autokick      : 1
mp_autoteambalance : 1
--------------
''');
      expect(serverCmds, containsAll(['mp_autokick', 'mp_autoteambalance']));

      final comp = RconCompleter(
        protocol: 'HL2',
        serverCommands: serverCmds,
        history: ['status', 'rcon_password leaked', 'custom_cmd 1'],
        maps: ['de_dust2', 'de_dust', 'de_nuke'],
      );

      final r1 = comp.complete('mp_auto');
      expect(r1.commonPrefix, 'mp_auto');
      expect(r1.candidates, ['mp_autokick', 'mp_autoteambalance']);

      final r2 = comp.complete('custom_');
      expect(r2.isUnique, isTrue);
      expect(r2.commonPrefix, 'custom_cmd');

      // Secret history entry must never be suggested.
      expect(comp.complete('rcon_p').candidates, isEmpty);

      // Map argument completion after changelevel
      final rMap = comp.complete('changelevel de_du');
      expect(rMap.commonPrefix, 'changelevel de_dust');
      expect(rMap.candidates, ['changelevel de_dust', 'changelevel de_dust2']);
    });
  });
}
