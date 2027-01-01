/// Frostbite bans: the id type, the timeout words and the ban list layout (12 R20, R21, R40).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

List<String> _words(Uint8List pk) {
  final bd = ByteData.sublistView(pk);
  final count = bd.getUint32(8, Endian.little);
  final words = <String>[];
  var off = 12;
  for (var i = 0; i < count; i++) {
    final len = bd.getUint32(off, Endian.little);
    off += 4;
    words.add(utf8.decode(pk.sublist(off, off + len)));
    off += len + 1;
  }
  return words;
}

const String _guid = 'EA_0123456789ABCDEF0123456789ABCDEF';

RconSet _set(String game) => rconSetFor(shippedCatalog(), shippedCatalog().byKey(game))!.$1;

void main() {
  for (final game in ['battlefield3', 'battlefield_bc2']) {
    group('12 R20 Frostbite bans of $game', () {
      test('12 R21 an EA guid is a bannable id', () {
        expect(rconBannableId(_guid), isTrue);
        expect(rconBannableId('EA_0123'), isFalse);
      });

      test('12 R20 the ban goes by guid with a seconds or perm timeout', () async {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final seen = <List<String>>[];
        net.tcpServer(
            '127.0.0.1',
            47200,
            FakeTcpServer(answer: (pk) {
              final w = _words(pk);
              seen.add(w);
              final seq = ByteData.sublistView(pk).getUint32(0, Endian.little) & 0x3FFFFFFF;
              final reply = w[0] == 'login.hashed' && w.length == 1 ? ['OK', '0011'] : ['OK'];
              return RconClient.frostbitePacket(seq, reply, response: true);
            }));
        final cl = RconClient(net, clock, '127.0.0.1', 47200, 'pw', _set(game));
        final p = RconPlayer('1', 'Alpha', _guid, '40', '');
        await clock.run(() => cl.ban(p, 60));
        await clock.run(() => cl.ban(p, 0));
        await clock.run(() => cl.unban(RconBan('ID', _guid, '')));
        cl.close();
        final cmds = seen.where((w) => w[0].startsWith('banList')).toList();
        expect(cmds, [
          ['banList.add', 'guid', _guid, 'seconds', '3600'],
          ['banList.save'],
          ['banList.add', 'guid', _guid, 'perm'],
          ['banList.save'],
          ['banList.remove', 'guid', _guid],
          ['banList.save'],
        ]);
      });

      test('Frostbite ban+kick aborts kick and save when banList.add is rejected, and changeLevel rejects failed runNextRound', () async {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        final seen = <List<String>>[];
        var rejectBan = true;
        var rejectRound = true;
        net.tcpServer(
          '127.0.0.1',
          47202,
          FakeTcpServer(answer: (pk) {
            final w = _words(pk);
            seen.add(w);
            final seq = ByteData.sublistView(pk).getUint32(0, Endian.little) & 0x3FFFFFFF;
            if (w[0] == 'login.hashed' && w.length == 1) return RconClient.frostbitePacket(seq, ['OK', '0011'], response: true);
            if (w[0] == 'banList.add' && rejectBan) return RconClient.frostbitePacket(seq, ['InvalidArguments'], response: true);
            if ((w[0] == 'mapList.runNextRound' || w[0] == 'admin.runNextRound') && rejectRound) {
              return RconClient.frostbitePacket(seq, ['CommandIsReadOnly'], response: true);
            }
            return RconClient.frostbitePacket(seq, ['OK'], response: true);
          }),
        );
        final cl = RconClient(net, clock, '127.0.0.1', 47202, 'pw', _set(game));
        final p = RconPlayer('', 'Alpha', _guid, '40', '');
        await expectLater(
          clock.run(() => cl.ban(p, 60, kick: true)),
          throwsA(isA<RconError>().having((e) => e.message, 'm', contains('InvalidArguments'))),
        );
        expect(seen.where((w) => w[0] == 'admin.kickPlayer'), isEmpty);
        expect(seen.where((w) => w[0] == 'banList.save'), isEmpty);

        // Connection stays open and usable after a logical rejection; stage-2 runNextRound rejection throws.
        seen.clear();
        await expectLater(
          clock.run(() => cl.changeLevel('0')),
          throwsA(isA<RconError>().having((e) => e.message, 'm', contains('CommandIsReadOnly'))),
        );
        expect(seen.where((w) => w[0] == 'login.hashed'), isEmpty, reason: 'logical rejection did not drop TCP session');

        // Once server accepts, ban+save+kick runs in order so a missing player on kick never prevents saving.
        seen.clear();
        rejectBan = false;
        rejectRound = false;
        await clock.run(() => cl.ban(p, 0, kick: true));
        expect(seen, [
          ['banList.add', 'guid', _guid, 'perm'],
          ['banList.save'],
          ['admin.kickPlayer', 'Alpha'],
        ]);
        cl.close();

        // Accepted ban + save tolerates a logical PlayerNotFound on trailing kick; refused save reports failure clearly.
        final seen2 = <List<String>>[];
        var rejectSave = false;
        net.tcpServer(
          '127.0.0.1',
          47203,
          FakeTcpServer(answer: (pk) {
            final w = _words(pk);
            seen2.add(w);
            final seq = ByteData.sublistView(pk).getUint32(0, Endian.little) & 0x3FFFFFFF;
            if (w[0] == 'login.hashed' && w.length == 1) return RconClient.frostbitePacket(seq, ['OK', '0011'], response: true);
            if (w[0] == 'admin.kickPlayer') return RconClient.frostbitePacket(seq, ['PlayerNotFound'], response: true);
            if (w[0] == 'banList.save' && rejectSave) return RconClient.frostbitePacket(seq, ['CommandIsReadOnly'], response: true);
            return RconClient.frostbitePacket(seq, ['OK'], response: true);
          }),
        );
        final cl2 = RconClient(net, clock, '127.0.0.1', 47203, 'pw', _set(game));
        await clock.run(() => cl2.ban(p, 0, kick: true));
        expect(seen2.where((w) => w[0] == 'banList.save'), hasLength(1));

        rejectSave = true;
        await expectLater(
          clock.run(() => cl2.ban(p, 0, kick: true)),
          throwsA(isA<RconError>().having((e) => e.message, 'm', contains('not saved'))),
        );
        cl2.close();
      });
    });
  }

  group('12 R40 Frostbite banList.list', () {
    test('12 R40 six words per ban, guid bans are listed with the whole id', () {
      final text = [
        'name', 'Bob', 'perm', '0', '0', 'cheating', //
        'guid', _guid, 'seconds', '3500', '0', '', //
        'ip', '10.0.0.5', 'rounds', '0', '2', 'x',
      ].join('\n');
      final bans = parseRconBans('$text\n', 'ID');
      expect(bans.map((b) => b.value).toList(), [_guid]);
    });

    test('12 R40 the trailing newline of a non empty reason does not shift the groups', () {
      final text = ['guid', _guid, 'perm', '0', '0', 'bad'].join('\n');
      expect(parseRconBans('$text\n', 'ID').map((b) => b.value).toList(), [_guid]);
    });
  });

  group('Frostbite mapList.list parsing and BF3 changeLevel index lookup', () {
    test('parseRconMaps, parseRconMapFiles, and bf3MapIndex parse BF3/BF4 tuples and BC2 Levels lines', () {
      final bf3Raw = [
        '3',
        '3',
        'MP_Subway',
        'ConquestLarge0',
        '2',
        'MP_001',
        'RushLarge0',
        '2',
        'MP_Subway',
        'TeamDeathMatch0',
        '1',
      ].join('\n');
      expect(parseRconMaps('$bf3Raw\n'), ['MP_Subway', 'MP_001']);
      expect(parseRconMapFiles('$bf3Raw\n'), [('MP_001', 'MP_001'), ('MP_Subway', 'MP_Subway')]);
      expect(bf3MapIndex('$bf3Raw\n', 'MP_Subway'), 0);
      expect(bf3MapIndex('$bf3Raw\n', 'mp_001'), 1);
      expect(bf3MapIndex('$bf3Raw\n', 'MP_Missing'), isNull);

      final bc2Raw = ['Levels/MP_001', 'Levels/BC1_Oasis_CQ'].join('\n');
      expect(parseRconMaps('$bc2Raw\n'), ['Levels/MP_001', 'Levels/BC1_Oasis_CQ']);
      expect(bf3MapIndex('$bc2Raw\n', 'levels/bc1_oasis_cq'), 1);
    });

    test('BF3 changeLevel resolves non-numeric map names to 0-based index and refuses unknown maps before runNextRound', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final seen = <List<String>>[];
      net.tcpServer(
        '127.0.0.1',
        47200,
        FakeTcpServer(answer: (pk) {
          final w = _words(pk);
          seen.add(w);
          final seq = ByteData.sublistView(pk).getUint32(0, Endian.little) & 0x3FFFFFFF;
          final List<String> reply;
          if (w[0] == 'login.hashed' && w.length == 1) {
            reply = ['OK', '0011'];
          } else if (w[0] == 'mapList.list') {
            reply = ['OK', '2', '3', 'MP_Subway', 'ConquestLarge0', '2', 'MP_001', 'RushLarge0', '2'];
          } else {
            reply = ['OK'];
          }
          return RconClient.frostbitePacket(seq, reply, response: true);
        }),
      );
      final cl = RconClient(net, clock, '127.0.0.1', 47200, 'pw', _set('battlefield3'));
      await clock.run(() => cl.changeLevel('MP_001'));
      final cmds = seen.where((w) => w[0].startsWith('mapList.')).toList();
      expect(cmds, [
        ['mapList.list'],
        ['mapList.setNextMapIndex', '1'],
        ['mapList.runNextRound'],
      ]);

      seen.clear();
      await expectLater(
        clock.run(() => cl.changeLevel('MP_NoSuchMap')),
        throwsA(isA<RconError>().having((e) => e.message, 'message', contains('MP_NoSuchMap'))),
      );
      expect(seen.where((w) => w[0] == 'mapList.runNextRound'), isEmpty);
      expect(seen.where((w) => w[0] == 'mapList.setNextMapIndex'), isEmpty);

      seen.clear();
      await clock.run(() => cl.changeLevel('0'));
      expect(seen.where((w) => w[0].startsWith('mapList.')).toList(), [
        ['mapList.setNextMapIndex', '0'],
        ['mapList.runNextRound'],
      ]);
      cl.close();
    });

    test('BF2 and BF3 protocol-aware parseRconMapFiles preserves rotation order and indices, and BF3 aborts runNextRound on index rejection', () async {
      final bf3Raw = [
        '3',
        '3',
        'MP_Subway',
        'ConquestLarge0',
        '2',
        'MP_001',
        'RushLarge0',
        '2',
        'MP_Subway',
        'TeamDeathMatch0',
        '1',
      ].join('\n');
      expect(parseRconMapFiles('$bf3Raw\n', protocol: 'BF3'), [
        ('0', 'MP_Subway (ConquestLarge0)'),
        ('1', 'MP_001'),
        ('2', 'MP_Subway (TeamDeathMatch0)'),
      ]);

      final bf2Raw = '3: "strike_at_karkand" gpm_cq 64\n0: "wake_island_2007" gpm_cq 64\n5: "strike_at_karkand" gpm_cq 32\n';
      expect(parseRconMapFiles(bf2Raw, protocol: 'BF2'), [
        ('3', 'strike_at_karkand (#3)'),
        ('0', 'wake_island_2007'),
        ('5', 'strike_at_karkand (#5)'),
      ]);

      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final seen = <List<String>>[];
      net.tcpServer(
        '127.0.0.1',
        47201,
        FakeTcpServer(answer: (pk) {
          final w = _words(pk);
          seen.add(w);
          final seq = ByteData.sublistView(pk).getUint32(0, Endian.little) & 0x3FFFFFFF;
          if (w[0] == 'login.hashed' && w.length == 1) return RconClient.frostbitePacket(seq, ['OK', '0011'], response: true);
          if (w[0] == 'mapList.setNextMapIndex') return RconClient.frostbitePacket(seq, ['InvalidMapIndex'], response: true);
          return RconClient.frostbitePacket(seq, ['OK'], response: true);
        }),
      );
      final cl = RconClient(net, clock, '127.0.0.1', 47201, 'pw', _set('battlefield3'));
      await expectLater(
        clock.run(() => cl.changeLevel('99')),
        throwsA(isA<RconError>().having((e) => e.message, 'm', contains('InvalidMapIndex'))),
      );
      expect(seen.where((w) => w[0] == 'mapList.runNextRound'), isEmpty);
      cl.close();
    });
  });
}
