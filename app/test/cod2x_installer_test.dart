import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/cod2x_installer.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/ui/games/cod2x_dialogs.dart';
import 'package:rehlsw_core/io.dart' show lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

Uint8List _fakeCod2Pe32({int entryRva = 0x0017DB54, String? markerAtStockOffset, String asciiPayload = ''}) {
  final minSize = markerAtStockOffset != null ? (0x19B6C0 + markerAtStockOffset.length + 16) : 512 + asciiPayload.length;
  final b = Uint8List(minSize);
  final bd = ByteData.sublistView(b);
  b[0] = 0x4D;
  b[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  b[0x80] = 0x50;
  b[0x81] = 0x45;
  bd.setUint16(0x80 + 6, 1, Endian.little);
  bd.setUint16(0x80 + 20, 0xE0, Endian.little);
  bd.setUint16(0x80 + 24, 0x010B, Endian.little);
  bd.setUint32(0x80 + 24 + 16, entryRva, Endian.little);
  bd.setUint32(0x80 + 24 + 28, 0x00400000, Endian.little);
  if (markerAtStockOffset != null) {
    final bytes = ascii.encode(markerAtStockOffset);
    b.setRange(0x19B6C0, 0x19B6C0 + bytes.length, bytes);
    b[0x19B6C0 + bytes.length] = 0;
  }
  if (asciiPayload.isNotEmpty) {
    final bytes = ascii.encode(asciiPayload);
    b.setRange(0x180, 0x180 + bytes.length, bytes);
  }
  return b;
}

Uint8List _fakeStockMiles() => _fakeCod2Pe32(entryRva: 0x1000, asciiPayload: 'Miles Sound System AIL_startup');

Uint8List _fakeCod2xDll() => _fakeCod2Pe32(
      entryRva: 0x2000,
      asciiPayload: 'CoD2x 1.4.6.8 mss32_original.dll Failed to load mss32_original.dll master.cod2x.me',
    );

Uint8List _storedZip(List<(String name, Uint8List data)> entries) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var offset = 0;
  int crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  for (final (name, data) in entries) {
    final nameBytes = utf8.encode(name);
    final crc = crc32(data);
    final lh = Uint8List(30 + nameBytes.length);
    final lbd = ByteData.sublistView(lh);
    lbd.setUint32(0, 0x04034B50, Endian.little);
    lbd.setUint16(4, 20, Endian.little);
    lbd.setUint32(14, crc, Endian.little);
    lbd.setUint32(18, data.length, Endian.little);
    lbd.setUint32(22, data.length, Endian.little);
    lbd.setUint16(26, nameBytes.length, Endian.little);
    lh.setRange(30, lh.length, nameBytes);
    out
      ..add(lh)
      ..add(data);
    final ch = Uint8List(46 + nameBytes.length);
    final cbd = ByteData.sublistView(ch);
    cbd.setUint32(0, 0x02014B50, Endian.little);
    cbd.setUint16(4, 20, Endian.little);
    cbd.setUint16(6, 20, Endian.little);
    cbd.setUint32(16, crc, Endian.little);
    cbd.setUint32(20, data.length, Endian.little);
    cbd.setUint32(24, data.length, Endian.little);
    cbd.setUint16(28, nameBytes.length, Endian.little);
    cbd.setUint32(42, offset, Endian.little);
    ch.setRange(46, ch.length, nameBytes);
    central.add(ch);
    offset += lh.length + data.length;
  }
  final cdBytes = central.takeBytes();
  out.add(cdBytes);
  final eocd = Uint8List(22);
  final ebd = ByteData.sublistView(eocd);
  ebd.setUint32(0, 0x06054B50, Endian.little);
  ebd.setUint16(8, entries.length, Endian.little);
  ebd.setUint16(10, entries.length, Endian.little);
  ebd.setUint32(12, cdBytes.length, Endian.little);
  ebd.setUint32(16, offset, Endian.little);
  out.add(eocd);
  return out.takeBytes();
}

class _MemDownloadTransport implements DownloadTransport {
  _MemDownloadTransport(this.files);
  final Map<String, Uint8List> files;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const <String, String>{}, bool head = false}) async {
    final b = files[url];
    if (b == null) {
      return DownloadResponse(404, const <String, String>{}, const Stream<List<int>>.empty());
    }
    return DownloadResponse(
      200,
      <String, String>{'content-length': '${b.length}'},
      head ? const Stream<List<int>>.empty() : Stream<List<int>>.value(b),
    );
  }
}

void main() {
  test('Cod2xInstaller installs end-to-end, updates detected version, blocks running game, and uninstalls cleanly', () async {
    final fs = MemLibFs();
    const exe = r'C:\Games\CoD2\CoD2MP_s.exe';
    final stockMiles = _fakeStockMiles();
    final proxyDll = _fakeCod2xDll();
    final zipBytes = _storedZip([('mss32.dll', proxyDll), ('mss32_original.dll', stockMiles)]);
    final release = cod2xReleaseAsset(size: zipBytes.length, sha256: sha256Hex(zipBytes));

    fs.writeAtomic(exe, _fakeCod2Pe32(markerAtStockOffset: 'pc_1.3_1_1'));
    fs.writeAtomic(r'C:\Games\CoD2\mss32.dll', stockMiles);

    final rawLib = Library(fs, r'C:\Data\reHLSW');
    final entry = LibraryEntry(id: 'cod2-1')
      ..gameKey = 'callofduty2'
      ..title = 'Call of Duty 2'
      ..exePath = exe
      ..path = r'C:\Games\CoD2';
    rawLib.entries.add(entry);
    final lib = AppLibrary(
      catalog,
      rawLib,
      fs: fs,
      transport: _MemDownloadTransport(<String, Uint8List>{release.url: zipBytes}),
      windows: true,
    );
    lib.detectVersions(force: true);
    expect(entry.buildVersion, '1.3');

    // Blocks install when CoD2MP_s.exe is running.
    final busyInst = Cod2xInstaller(
      library: lib,
      isWindows: true,
      runningNames: () => <String>{'CoD2MP_s.exe'},
      releaseAsset: release,
      expectedMssSize: proxyDll.length,
      expectedMssSha256: sha256Hex(proxyDll),
      expectedOrigMilesSha256: sha256Hex(stockMiles),
      inflate: lanInflate,
    );
    final busyOutcome = await busyInst.install(entry, JobState());
    expect(busyOutcome.ok, isFalse);
    expect(busyOutcome.error, contains('Close Call of Duty 2'));

    // Full install succeeds when not running and updates entry.buildVersion to CoD2x.
    final inst = Cod2xInstaller(
      library: lib,
      isWindows: true,
      runningNames: () => <String>{'explorer.exe'},
      releaseAsset: release,
      expectedMssSize: proxyDll.length,
      expectedMssSha256: sha256Hex(proxyDll),
      expectedOrigMilesSha256: sha256Hex(stockMiles),
      inflate: lanInflate,
    );
    final outcome = await inst.install(entry, JobState());
    expect(outcome.ok, isTrue);
    expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), proxyDll);
    expect(fs.read(r'C:\Games\CoD2\mss32_original.dll', max: 1024 * 1024), stockMiles);
    expect(entry.buildVersion, 'CoD2x');

    // Reversible uninstall restores stock Miles and version 1.3.
    final un = await inst.uninstall(entry);
    expect(un.ok, isTrue);
    expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), stockMiles);
    expect(fs.exists(r'C:\Games\CoD2\mss32_original.dll'), isFalse);
    expect(entry.buildVersion, '1.3');
  });

  testWidgets('showCod2xConsentDialog names github.com/callofduty2x/CoD2x, Stock 1.3, and updater disclosure', (t) async {
    bool? agreed;
    await t.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      RehlswHost(
        child: Builder(
          builder: (ctx) => GestureDetector(
            key: const ValueKey<String>('open-consent'),
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              agreed = await showCod2xConsentDialog(ctx, gameDir: r'C:\Games\CoD2');
            },
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey<String>('open-consent')));
    await t.pumpAndSettle();

    expect(find.textContaining('github.com/callofduty2x/CoD2x'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Patch 1.3'), findsAtLeastNWidgets(1));
    expect(find.textContaining('master.cod2x.me/api/updater/check'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('cod2x-consent:cancel')));
    await t.pumpAndSettle();
    expect(agreed, isFalse);
  });
}
