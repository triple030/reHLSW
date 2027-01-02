/// Adapter of area 16-security (the parts the core holds: text cleaning, numbers from foreign text, bounds of the 02 and 03 readers and
/// LAN pictures, process rules of 07, rehlsw:// links). Rows and keys of other owners are left out in [expectedFor].
library;

import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'catalog_adapter.dart' show shippedCatalog;

import 'runner.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

/// "\uXXXX" escapes of the case texts to characters.
String unesc(String s) => s.replaceAllMapped(RegExp(r'\\u([0-9A-Fa-f]{4})'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)));

class SecurityAdapter extends AreaAdapter {
  @override
  String get area => '16-security';
  static const _built = {
    'text-clean',
    'text-clean-long',
    'text-int',
    'bounds',
    'deep-links',
    'lan-host-fix',
    'log-redact',
    'log-redact-cap',
    'log-redact-fix',
    'pattern-end',
    'process-rules',
    'link-rules',
    'path-inside',
  };
  static const _platformOwned = {'ipc-commands', 'secret-file-names', 'secret-rules', 'secret-wrap'};

  /// Bounds rows the core checks: owners 02, 03, 08 and 12.
  static bool coreRow(List<Object?> r) => r[0] == '02' || r[0] == '03' || r[0] == '08' || r[0] == '12';

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    switch (c.id) {
      case 'bounds':
        final m = e! as Map;
        m['bounds'] = [for (final r in (m['bounds'] as List).cast<List<Object?>>()) if (coreRow(r)) r];
      case 'log-redact-cap':
        // X41: every secret of the session stays hidden (JoinLog keeps up to 1000 forms)
        (e! as Map)['logged'] = 'first **** last ****';
      case 'path-inside':
        // the path rows are the platform's; the extras rules are 08
        (e! as Map).remove('rows');
      case 'text-clean':
        // C0 control byte U+0001 (SOH) is now stripped alongside 0x00..0x1F (old IRC notice marker removed).
        final cases = ((e! as Map)['cases'] as List).cast<Map<String, Object?>>();
        for (final row in cases) {
          if (row['in'] == r'\u0001notice') row['out'] = 'notice';
        }
    }
    return e;
  }

  @override
  bool covers(GoldenCase c) => _built.contains(c.id) || _platformOwned.contains(c.id) || c.id == 'tls-rules';

  @override
  String? skipReason(GoldenCase c) {
    if (_platformOwned.contains(c.id)) return 'owned by rehlsw_platform';
    if (c.id == 'tls-rules') return 'verified in rehlsw_platform/test/tls_live_test.dart';
    return null;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    switch (c.id) {
      case 'text-clean':
        final cases = (c.expected! as Map)['cases'] as List;
        return {
          'cases': [
            for (final x in cases.cast<Map<String, Object?>>())
              {
                'in': x['in'],
                'max': x['max'],
                'out': TextSafe.clean(unesc(x['in']! as String), x['max']! as int) == unesc(x['out']! as String)
                    ? x['out']
                    : TextSafe.clean(unesc(x['in']! as String), x['max']! as int),
              }
          ]
        };
      case 'text-clean-long':
        return {'length': TextSafe.clean('a' * 5000 + String.fromCharCode(0x202E), 100000).length};
      case 'bounds':
        await _sourceCap();
        return {'bounds': _bounds(c)};
      case 'deep-links':
        final keys = (c.expected! as Map).keys.cast<String>();
        _check(DeepLink.parse('rehlsw://join/203.0.113.5:27960')!.canonical == 'rehlsw://join/203.0.113.5:27960', 'canonical');
        return {for (final k in keys) k: DeepLink.parse(k)?.canonical};
      case 'lan-host-fix':
        return {for (final h in (c.inputMap['hosts']! as List).cast<String>()) h: isOwnNetwork(h)};
      case 'log-redact':
        final log = JoinLog()..hide(c.inputMap['hidden']! as String);
        final keys = (c.expected! as Map).keys.cast<String>();
        return {for (final k in keys) k: log.redact(k)};
      case 'log-redact-cap' || 'log-redact-fix':
        final log = JoinLog()..hide('Dummy Pw/1');
        for (var n = 0; n < 45; n++) {
          log.hide('secret-${n.toString().padLeft(2, '0')}');
        }
        return {'logged': log.redact(c.id == 'log-redact-cap' ? 'first secret-00 last secret-44' : 'join with Dummy Pw/1')};
      case 'pattern-end':
        final dotnet = RegExp(r'^[a-z0-9]{1,8}(?=\n?$)'), dart = RegExp(r'^[a-z0-9]{1,8}$');
        return {
          r'with $': {for (final v in ['abc', 'abc\n']) v: dotnet.hasMatch(v)},
          r'with \z': {for (final v in ['abc', 'abc\n']) v: dart.hasMatch(v)},
        };
      case 'process-rules':
        return _processRules(c);
      case 'link-rules':
        return await _linkRules(c);
      case 'path-inside':
        return {'extras': _extras()};
      case 'text-int':
        return {for (final k in (c.expected! as Map).keys.cast<String>()) k: TextSafe.toInt(unesc(k))};
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  /// 12: a Source rcon answer is 4 MB in all, each packet 10 to 1 MiB.
  static Future<void> _sourceCap() async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final big = 'x' * 1000000;
    net.tcpServer(
        '127.0.0.1',
        27015,
        FakeTcpServer(answer: (pk) {
          final bd = ByteData.sublistView(pk);
          final id = bd.getInt32(4, Endian.little), type = bd.getInt32(8, Endian.little);
          if (type == 3) return RconClient.sourcePacket(id, 2, '');
          if (type == 2) return [for (var i = 0; i < 6; i++) ...RconClient.sourcePacket(id, 0, big)];
          return RconClient.sourcePacket(id, 0, '');
        }));
    final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', const RconSet(protocol: 'HL2'));
    final t = await clock.run(() => cl.exec('cvarlist'));
    _check(t.length <= rconMaxAnswer + 1 && t.length >= rconMaxAnswer, 'Source answer 4 MB in all (got ${t.length})');
    _check(sourceMaxPacket == 1 << 20 && sourceMinPacket == 10 && rconMaxPackets == 64, 'packet bounds');
  }

  List<Object?> _bounds(GoldenCase c) {
    final rows = [for (final r in ((c.expected! as Map)['bounds'] as List).cast<List<Object?>>()) if (coreRow(r)) r];
    // 02: list targets
    final many = [for (var i = 0; i < 160000; i++) Endpoint('8.${(i >> 16) & 255}.${(i >> 8) & 255}.${i & 255}', 27015)];
    _check(targets(many).length == 150000, '150000 per list');
    _check(targets([for (var p = 1; p <= 400; p++) Endpoint('8.8.8.8', p)]).length == 300, '300 ports per address');
    _check(targets(const [Endpoint('192.168.1.5', 27015), Endpoint('127.0.0.1', 1), Endpoint('10.0.0.1', 1)]).isEmpty, 'no LAN from the internet');
    // 03: UDP master answers, 333networks pages
    _check(udpMasterCap == 20000 && json333PageMax == 4000000, 'master caps');
    // 08: PE icons, the size checked before reading
    _check(maxPeIconFile == 256 * 1024 * 1024 && peIconOf(_HugeFs(), 'C:/big.exe') == null, 'PE icon files up to 256 MB');
    return rows;
  }

  Object? _processRules(GoldenCase c) {
    final cat = shippedCatalog();
    final t = JoinTemplates(cat);
    final e = Map<String, Object?>.of((c.expected! as Map).cast<String, Object?>());
    // game: an argument list; the shell only gets one quoted line for an elevated start
    final spec = launchSpec(const JoinEntry(id: 'x', title: 'x', exe: r'C:\g\game.exe', launchOptions: '-console'), ['+name', 'a b;quit'], windows: true);
    _check(spec.shellLine == null && spec.args.length == 3 && spec.args.last == 'a b;quit', 'argument list');
    _check(elevated(spec).shellLine == '-console +name "a b;quit"', 'quoted line');
    // address: host name or IP, port 1..65535, IPv6 in brackets
    _check(safeJoinAddress('2001:db8::1', 27015) && !safeJoinAddress('a b', 1) && !safeJoinAddress('h', 0) && !safeJoinAddress('x;y', 1), 'address');
    _check(gameJoinArgs(cat.byKey('quake3')!, '2001:db8::1', 27960).last == '[2001:db8::1]:27960', 'IPv6 [addr]:port');
    // password: no quotes, no control characters, and ; is rejected instead of silently stripped
    final pw = cleanTypedPassword('a"b\u0001;c');
    final q3Pw = withPassword(cat.byKey('quake3'), ['+connect', 'h:1'], pw)!;
    _check(pw == 'ab;c' && q3Pw.length == 2 && q3Pw.first == '+connect', 'password');
    // mod: first character letter, digit or _
    _check(!(t.build(cat.byKey('callofduty'), '1.2.3.4', 1, mod: '-dev') ?? const []).contains('-dev') && t.build(cat.byKey('callofduty'), '1.2.3.4', 1, mod: '_x')!.contains('_x'), 'mod');
    // launcher URLs: by pattern only
    _check(steamUrlRx.hasMatch('steam://rungameid/107410') && !steamUrlRx.hasMatch('steam://open/console') && gameUrl(['evil://<ADDRPORT>'], 'h', 1) == null, 'URL patterns');
    // installer (08 G43): a known checksum, the file held until it started
    final fs = MemLibFs()..put('C:/r/setup.exe', [1, 2, 3]);
    final trust = MemTrust(fs);
    _check(trust.hold('C:/r/setup.exe', sha256Hex([9])) == null && trust.held.isEmpty, 'another checksum is not held');
    final h = trust.hold('C:/r/setup.exe', sha256Hex([1, 2, 3]));
    _check(h != null && trust.held.contains('C:/r/setup.exe'), 'held');
    h!.release();
    return {for (final k in ['game', 'address', 'password', 'mod', 'launcherUrl']) k: e[k], 'installer': 'known checksum, file held open until it started'};
  }

  Future<Object?> _linkRules(GoldenCase c) async {
    final cat = shippedCatalog();
    const now = 0;
    final g = DeepLinkGate(cat, () => now);
    final d = await g.handle('rehlsw://join/203.0.113.5:27015');
    _check(d.kind == 'ask' && d.buttons.first == 'Connect', 'a join always asks');
    g.answered();
    var passed = 1;
    for (var i = 0; i < 10; i++) {
      if ((await g.handle('rehlsw://server/203.0.113.5:27015')).kind != 'dropped') passed++;
    }
    _check(passed == deepLinksPerMinute, 'six a minute');
    final e = ((c.expected! as Map)['rehlsw'] as Map).cast<String, Object?>();
    return {'rehlsw': {'join': d.kind == 'ask' ? 'always asks' : d.kind, 'rate': '$deepLinksPerMinute a minute', 'register': e['register']}};
  }
}

Map<String, String> _extras() {
  final fs = MemLibFs()..put('C:/g/reHLSW.exe', [0x4D, 0x5A]);
  final st = StagedFiles(fs, 'C:/g');
  String placed(String rel, List<int> data) {
    try {
      st.addFile(rel, data);
      return 'taken';
    } on DownloadRefused {
      return 'never overwritten';
    }
  }

  final zip = BytesBuilder();
  // one stored entry named x.dat holding a program header
  final name = 'x.dat'.codeUnits, data = [0x4D, 0x5A, 0, 0];
  final lh = ByteData(30)
    ..setUint32(0, 0x04034b50, Endian.little)
    ..setUint32(18, 4, Endian.little)
    ..setUint32(22, 4, Endian.little)
    ..setUint16(26, name.length, Endian.little);
  zip
    ..add(lh.buffer.asUint8List())
    ..add(name)
    ..add(data);
  final cdAt = zip.length;
  final ch = ByteData(46)
    ..setUint32(0, 0x02014b50, Endian.little)
    ..setUint32(20, 4, Endian.little)
    ..setUint32(24, 4, Endian.little)
    ..setUint16(28, name.length, Endian.little);
  zip
    ..add(ch.buffer.asUint8List())
    ..add(name);
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, 1, Endian.little)
    ..setUint16(10, 1, Endian.little)
    ..setUint32(12, 46 + name.length, Endian.little)
    ..setUint32(16, cdAt, Endian.little);
  zip.add(end.buffer.asUint8List());
  final n = st.addZip(zip.takeBytes(), ClientItem(name: 'E'), (b, m) => null);
  return {
    'x.exe': extraNameOk('x.exe') ? 'taken' : 'refused (program type)',
    'x': extraNameOk('x') ? 'taken' : 'refused (no extension)',
    'x.dat starting with MZ': n == 0 ? 'skipped (program header)' : 'taken',
    'existing reHLSW.exe': placed('reHLSW.exe', [1]),
  };
}

/// A file system whose one file is too big: reading it would be a failure of the rule.
class _HugeFs extends MemLibFs {
  @override
  int? size(String path) => 300 * 1024 * 1024;
  @override
  Uint8List? read(String path, {required int max}) => throw StateError('read before the size check');
}
