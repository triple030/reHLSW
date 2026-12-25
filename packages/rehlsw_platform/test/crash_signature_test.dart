// The reports of this program carry Dart frames (`#0  Name.method (package:...)`);
// their signature must name them, else every StateError of every place groups as one crash (15 B82a).
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  const dart = 'reHLSW 0.1.0 (windows)\nTime 2026-12-02T04:00:00.000Z\n\nException\n\nStateError: Bad state: No element\n'
      '#0      ListBase.first (dart:collection/list.dart:56:5)\n'
      '#1      ServersModel.sortBy (package:rehlsw/core/servers_model.dart:812:20)\n'
      '#2      _ServersWindowState.build.<anonymous closure> (package:rehlsw/ui/servers/servers_window.dart:1400:9)\n'
      '<asynchronous suspension>\n'
      '#3      _rootRunUnary (dart:async/zone.dart:1422:47)\n';

  test('Dart frames make the signature (B82a)', () {
    expect(CrashUpload.signature(dart),
        'StateError | ListBase.first | ServersModel.sortBy | _ServersWindowState.build.<anonymous closure>');
  });

  test('two places of one error type are two signatures (B82a)', () {
    final other = dart.replaceAll('ServersModel.sortBy', 'LibraryModel.pick');
    expect(CrashUpload.signature(other), isNot(CrashUpload.signature(dart)));
  });

  test('.NET frames as before (B82)', () {
    const net = 'x\n\nException\n\nSystem.InvalidOperationException: no\n   at A.B.C(Int32 x)\n   at D.E()\n';
    expect(CrashUpload.signature(net), 'System.InvalidOperationException | A.B.C | D.E');
  });

  test('split-debug-info address frames make stable signatures', () {
    const split = 'reHLSW 0.1.0 (windows)\n\nException\n\nStateError: Bad state: No element\n'
        'Warning: This VM has been configured to produce stack traces that violate the Dart standard.\n'
        '*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***\n'
        '    #00 abs 00007ff81235abcd virt 000000000001abcd _kDartIsolateSnapshotInstructions+0x15bcd\n'
        '    #01 abs 00007ff81236def0 virt 000000000002def0 _kDartIsolateSnapshotInstructions+0x28ef0\n'
        '    #02 abs 00007ff812371234 virt 0000000000031234 _kDartIsolateSnapshotInstructions+0x2c234\n';
    expect(
      CrashUpload.signature(split),
      'StateError | _kDartIsolateSnapshotInstructions+0x15bcd | _kDartIsolateSnapshotInstructions+0x28ef0 | _kDartIsolateSnapshotInstructions+0x2c234',
    );
    const virtOnly = 'reHLSW 0.1.0 (windows)\n\nException\n\nRangeError: bad\n'
        '    #00 abs 00007ff81235abcd virt 000000000001abcd\n'
        '    #01 abs 00007ff81236def0 virt 000000000002def0\n';
    expect(CrashUpload.signature(virtOnly), 'RangeError | virt:000000000001abcd | virt:000000000002def0');
  });
}
