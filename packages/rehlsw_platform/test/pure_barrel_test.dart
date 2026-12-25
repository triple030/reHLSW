// pure.dart builds for the web: no dart:io, dart:ffi or dart:isolate behind it, no 64 bit integers, no name lost.
import 'dart:io' as io;
import 'dart:math';

import 'package:rehlsw_platform/pure.dart' as pure;
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:rehlsw_platform/src/settings/settings_io_defaults_io.dart' as io_defaults;
import 'package:rehlsw_platform/src/settings/settings_io_defaults_stub.dart' as web_defaults;
import 'package:test/test.dart';

import '../../rehlsw_core/test/support/web_graph.dart';

void main() {
  final graph = WebGraph.walk('lib/pure.dart');

  test('the walk reaches the pure half', () {
    for (final f in ['settings.dart', 'flow.dart', 'update_list.dart', 'deep_link.dart', 'settings_io_defaults_stub.dart', 'api.dart']) {
      expect(graph.files.any((x) => x.endsWith(f)), isTrue, reason: f);
    }
    expect(graph.files.any((x) => x.endsWith('updater.dart') || x.endsWith('fs_io.dart')), isFalse);
  });

  test('no dart:io, dart:ffi or dart:isolate on the web', () => expect(graph.forbidden, isEmpty));

  test('no 64 bit lists, shifts or literals', () => expect(graph.hazards(), isEmpty));

  test('every file of the full barrel without dart:io or dart:ffi behind it is in pure.dart', () {
    final full = io.File('lib/rehlsw_platform.dart').readAsStringSync(), web = io.File('lib/pure.dart').readAsStringSync();
    expect(full, contains("export 'pure.dart';"));
    for (final d in io.Directory('lib/src').listSync(recursive: true).whereType<io.File>()) {
      final rel = d.path.replaceAll(r'\', '/');
      if (rel.contains('settings_io_defaults_')) continue; // internal
      final line = "export '${rel.substring(rel.indexOf('src/'))}';";
      final isPure = WebGraph.walk(d.path).forbidden.isEmpty;
      expect(web.contains(line), isPure, reason: '$line in pure.dart');
      expect(full.contains(line), !isPure, reason: '$line in rehlsw_platform.dart');
    }
  });

  test('both barrels hold the same types', () {
    final Fs fs = pure.MemFs();
    expect(fs, isA<MemFs>());
    expect(const IoFs(), isA<pure.Fs>());
    expect(LookError('x'), isA<pure.LookError>());
    expect(pure.UpdateFlow.reasonOf(LookError('no answer'), 'plain'), 'no answer');
  });

  test('settings on the web: the default error line and pause do nothing; on the desktop they wait', () {
    final w = Stopwatch()..start();
    web_defaults.defaultErrorLine('not shown');
    web_defaults.defaultPause(const Duration(seconds: 5));
    expect(w.elapsedMilliseconds, lessThan(1000));
    w.reset();
    io_defaults.defaultPause(const Duration(milliseconds: 30));
    expect(w.elapsedMilliseconds, greaterThanOrEqualTo(25));
  });

  group('parseIPv6 reads what the system parser reads', () {
    // Windows refuses a :: that stands for one group at the start (::2:3:4:5:6:7:8), a valid text (RFC 4291 2.2) that
    // Linux reads: it is asked with the group written out
    final oneGroup = RegExp(r'^::(?=[^:]+(:[^:]+){6}$|[^:]+(:[^:.]+){4}:[^:]*\.[^:]*$)');
    // and Windows reads a dotted tail with leading zeros (::01.2.3.4), which Linux and our parseIPv4 refuse
    final zeroTail = RegExp(r'[:.]0\d+(\.|$)');
    List<int>? system(String s) {
      if (!s.contains(':') || s.contains('%') || s.length > 45) return null;
      if (s.contains('.') && zeroTail.hasMatch(s.substring(s.lastIndexOf(':')))) return null;
      final a = io.InternetAddress.tryParse(s.replaceFirst(oneGroup, '0:'));
      return a == null || a.type != io.InternetAddressType.IPv6 ? null : a.rawAddress;
    }

    test('hand cases', () {
      for (final s in [
        '::', '::1', '1::', '::ffff:1.2.3.4', '::1.2.3.4', '1:2:3:4:5:6:7:8', '1:2:3:4:5:6:1.2.3.4', 'FE80::A', '1::2::3', ':1', '1:', ':::', //
        '1:2:3:4:5:6:7', '1:2:3:4:5:6:7:8:9', '1:2:3:4:5:6:7::', '::2:3:4:5:6:7:8', '1::3:4:5:6:7:8', '1:2:3:4::5:6:7:8', '12345::', '00001::', //
        '0001::', 'g::', '::1.2.3', '::1.2.3.4.5', '::1.2.3.256', '::01.2.3.4', '::1.2.3.04', '::1.2.3.4:5', '1.2.3.4::', '::-1', '::+1', '::0x1', //
        ' ::1', '::1 ', '::1\n', '[::1]', '::1/64', '::1..2', '::.1.2.3', '::1.2.3.', '1:2:3:4:5:6:7:1.2.3.4', '::1.2.3.0000', '::1.2.3.', ':', //
      ]) {
        expect(parseIPv6(s), system(s), reason: '"$s"');
      }
    });

    test('60000 random texts', () {
      final rnd = Random(7);
      const parts = ['0', '1', 'ff', 'FFFF', '0db8', '00001', '10000', '1.2.3.4', '01.2.3.4', '255.255.255.255', '256.1.1.1', 'g', '', '', ':', '-1', '+1', ' '];
      var valid = 0;
      for (var i = 0; i < 60000; i++) {
        // half of them near valid: eight groups or a gap, then one part swapped
        final n = i.isEven ? 1 + rnd.nextInt(10) : 8;
        final g = [for (var k = 0; k < n; k++) i.isEven ? parts[rnd.nextInt(parts.length)] : rnd.nextInt(65536).toRadixString(16)];
        if (i.isOdd && rnd.nextBool()) g[rnd.nextInt(n)] = parts[rnd.nextInt(parts.length)];
        final s = g.join(':');
        final want = system(s);
        if (want != null) valid++;
        expect(parseIPv6(s), want, reason: '"$s"');
      }
      expect(valid, greaterThan(10000));
    });
  });
}
