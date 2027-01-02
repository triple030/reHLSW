/// Unit and flow tests for Call of Duty 4 local binary detection, PunkBuster plumbing, and pre-launch diagnostics.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/q3.dart' show Quake3Family;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

/// Builds a minimal valid PE32 binary placing [cmp1]/[cmp2] at VA `0x006748CE` (imageBase `0x00400000`).
Uint8List _fakeIw3mpPe(int cmp1, int cmp2) {
  // ImageBase = 0x00400000, target RVA = 0x002748CE.
  // Section .text: VirtualAddress = 0x00274000, VirtualSize = 0x1000, PointerToRawData = 0x200, SizeOfRawData = 0x1000.
  // File offset for RVA 0x002748CE = 0x200 + 0x8CE = 0xACE.
  final buf = Uint8List(0x1200);
  final bd = ByteData.sublistView(buf);
  // DOS header
  buf[0] = 0x4D; // M
  buf[1] = 0x5A; // Z
  bd.setUint32(0x3C, 0x80, Endian.little); // e_lfanew
  // PE header at 0x80
  buf[0x80] = 0x50; // P
  buf[0x81] = 0x45; // E
  bd.setUint16(0x80 + 6, 1, Endian.little); // NumberOfSections
  bd.setUint16(0x80 + 20, 0xE0, Endian.little); // SizeOfOptionalHeader
  // Optional header at 0x98
  bd.setUint16(0x98, 0x010B, Endian.little); // PE32 magic
  bd.setUint32(0x98 + 28, 0x00400000, Endian.little); // ImageBase
  // Section header at 0x80 + 24 + 0xE0 = 0x178
  const sec = 0x178;
  bd.setUint32(sec + 8, 0x1000, Endian.little); // VirtualSize
  bd.setUint32(sec + 12, 0x00274000, Endian.little); // VirtualAddress
  bd.setUint32(sec + 16, 0x1000, Endian.little); // SizeOfRawData
  bd.setUint32(sec + 20, 0x200, Endian.little); // PointerToRawData
  // Signature bytes at file offset 0xACE
  bd.setUint32(0xACE, cmp1, Endian.little);
  bd.setUint32(0xACE + 4, cmp2, Endian.little);
  return buf;
}

/// Builds a minimal valid PE binary of [size] bytes with the given PE COFF [timeDateStamp].
Uint8List _fakePbPe(int size, int timeDateStamp) {
  final buf = Uint8List(size);
  final bd = ByteData.sublistView(buf);
  buf[0] = 0x4D;
  buf[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  buf[0x80] = 0x50;
  buf[0x81] = 0x45;
  bd.setUint32(0x80 + 8, timeDateStamp, Endian.little);
  return buf;
}

void main() {
  final cat = shippedCatalog();
  final cod4 = cat.byKey('callofduty4')!;

  group('CoD4 PE binary, CoD4X shim, and PunkBuster detection', () {
    test('identifies all 9 PE VA 0x006748CE signatures and stays silent on unknown binaries', () {
      const cases = <(int, int, Cod4ExeKind, String)>[
        (0x48C28BFF, 0x74481774, Cod4ExeKind.legacy, '1.0'),
        (0xE80875FF, 0xFFFFFEEF, Cod4ExeKind.legacy, '1.1'),
        (0x89C53300, 0x458BFC45, Cod4ExeKind.legacy, '1.2'),
        (0x8C0F01FE, 0xFFFFFF79, Cod4ExeKind.legacy, '1.3'),
        (0x6A000072, 0x1075FF01, Cod4ExeKind.legacy, '1.4'),
        (0xC08510C4, 0x7D8B0874, Cod4ExeKind.legacy, '1.5'),
        (0xEBE4458B, 0x40C03313, Cod4ExeKind.legacy, '1.6'),
        (0xF02C7DE8, 0xE44589FF, Cod4ExeKind.retail17, '1.7'),
        (0xE9FFC883, 0x00000552, Cod4ExeKind.steam18, '1.8'),
      ];
      for (final (c1, c2, wantKind, wantVer) in cases) {
        final fs = MemLibFs()..put(r'C:\Games\CoD4\iw3mp.exe', _fakeIw3mpPe(c1, c2));
        expect(inspectCod4ExeVersion(fs, r'C:\Games\CoD4\iw3mp.exe'), (wantKind, wantVer), reason: wantVer);
      }

      // Unknown or modified binary maps strictly to unknown (zero false warnings).
      final unknownFs = MemLibFs()..put(r'C:\Games\CoD4\iw3mp.exe', _fakeIw3mpPe(0x11223344, 0x55667788));
      expect(inspectCod4ExeVersion(unknownFs, r'C:\Games\CoD4\iw3mp.exe'), (Cod4ExeKind.unknown, ''));

      // Conservative version.inf + build 568 fallback when PE VA is absent.
      final infFs = MemLibFs()
        ..put(r'C:\Games\CoD4\iw3mp.exe', latin1.encode('CoD4 MP 1.7 build 568 win-x86'))
        ..put(r'C:\Games\CoD4\version.inf', latin1.encode('ExtVersion=1.7\n'));
      expect(inspectCod4ExeVersion(infFs, r'C:\Games\CoD4\iw3mp.exe'), (Cod4ExeKind.retail17, '1.7'));
    });

    test('detects active CoD4X shim + AppData protocol/version and respects legacymode 1', () {
      final fs = MemLibFs()
        ..put(r'C:\Games\CoD4\iw3mp.exe', _fakeIw3mpPe(0xF02C7DE8, 0xE44589FF))
        ..put(r'C:\Games\CoD4\miles32.dll', const [0x4D, 0x5A])
        ..put(r'C:\Games\CoD4\mss32.dll', latin1.encode('MZ...StartLauncher...get_mss32_version...'))
        ..put(r'C:\Users\Alice\AppData\Local\CallofDuty4MW\bin\launcher.dll', const [0x4D, 0x5A])
        ..put(r'C:\Users\Alice\AppData\Local\CallofDuty4MW\bin\cod4x_018\cod4x_018.dll', latin1.encode('CoD4 MP 18.0'))
        ..put(r'C:\Users\Alice\AppData\Local\CallofDuty4MW\bin\cod4x_021\cod4x_021.dll', latin1.encode('CoD4 MP 21.8'));

      final active = detectCod4Install(
        fs,
        r'C:\Games\CoD4\iw3mp.exe',
        localAppData: r'C:\Users\Alice\AppData\Local',
      );
      expect(active.exeKind, Cod4ExeKind.retail17);
      expect(active.hasCod4xShim, isTrue);
      expect(active.hasCod4xLauncher, isTrue);
      expect(active.cod4xMaxProtocol, 21);
      expect(active.cod4xVersion, '21.8');
      expect(active.cod4xActive, isTrue);
      expect(active.isCod4xInstallEligible, isFalse);

      // Passing +set legacymode 1 deactivates CoD4X for that launch without touching files.
      final legacyMode = detectCod4Install(
        fs,
        r'C:\Games\CoD4\iw3mp.exe',
        localAppData: r'C:\Users\Alice\AppData\Local',
        launchOptions: '+set com_introPlayed 1 +set legacymode 1',
      );
      expect(legacyMode.hasCod4xShim, isTrue);
      expect(legacyMode.cod4xActive, isFalse);

      // Missing miles32.dll means shim is NOT considered active.
      fs.delete(r'C:\Games\CoD4\miles32.dll');
      final broken = detectCod4Install(
        fs,
        r'C:\Games\CoD4\iw3mp.exe',
        localAppData: r'C:\Users\Alice\AppData\Local',
      );
      expect(broken.hasCod4xShim, isFalse);
      expect(broken.cod4xActive, isFalse);
    });

    test('detects modern vs 2007 PunkBuster pbcl.dll across game dir and LocalAppData conflict', () {
      final fs = MemLibFs()
        ..put(r'C:\Games\CoD4\iw3mp.exe', _fakeIw3mpPe(0xF02C7DE8, 0xE44589FF))
        ..put(r'C:\Games\CoD4\pb\pbcl.dll', _fakePbPe(967165, 0x50522BB2));

      final healthy = detectCod4Install(
        fs,
        r'C:\Games\CoD4\iw3mp.exe',
        localAppData: r'C:\Users\Alice\AppData\Local',
      );
      expect(healthy.gamePbState, Cod4PbState.modern);
      expect(healthy.localAppDataPbState, Cod4PbState.missing);
      expect(healthy.hasModernPb, isTrue);
      expect(healthy.hasPbConflict, isFalse);
      expect(healthy.pbMissingOrOutdated, isFalse);

      // Adding an outdated 2007 LocalAppData pbcl.dll shadows the modern game dir copy -> conflict!
      fs.put(r'C:\Users\Alice\AppData\Local\PunkBuster\COD4\pb\pbcl.dll', _fakePbPe(774144, 0x47100000));
      final conflict = detectCod4Install(
        fs,
        r'C:\Games\CoD4\iw3mp.exe',
        localAppData: r'C:\Users\Alice\AppData\Local',
      );
      expect(conflict.localAppDataPbState, Cod4PbState.outdated2007);
      expect(conflict.hasPbConflict, isTrue);
      expect(conflict.hasModernPb, isFalse);
      expect(conflict.pbMissingOrOutdated, isTrue);

      // Unknown modern-timestamp PE stays unverified (no false warning, no auto-inject).
      fs.delete(r'C:\Users\Alice\AppData\Local\PunkBuster\COD4\pb\pbcl.dll');
      fs.put(r'C:\Games\CoD4\pb\pbcl.dll', _fakePbPe(800000, 0x55000000));
      final unverified = detectCod4Install(
        fs,
        r'C:\Games\CoD4\iw3mp.exe',
        localAppData: r'C:\Users\Alice\AppData\Local',
      );
      expect(unverified.gamePbState, Cod4PbState.unverified);
      expect(unverified.hasModernPb, isFalse);
      expect(unverified.pbMissingOrOutdated, isFalse);
    });

    test('Q3 parser keeps ServerRecord.proto == 0 while plumbing nullable punkBuster and cod4ProtocolOf', () {
      final fam = Quake3Family();
      Uint8List pkt(String body) => concatBytes([const [0xFF, 0xFF, 0xFF, 0xFF], latin1Bytes(body)]);
      final recOn = fam.parse(
        cod4,
        pkt('statusResponse\n\\sv_hostname\\Stock PB\\mapname\\mp_crash\\sv_maxclients\\32\\shortversion\\1.7\\protocol\\6\\sv_punkbuster\\1\n'),
        const Endpoint('198.51.100.10', 28960),
        25,
      )!;
      expect(recOn.proto, 0, reason: 'CRITICAL INVARIANT: never populate ServerRecord.proto for Q3/CoD4');
      expect(recOn.punkBuster, isTrue);
      expect(cod4ProtocolFromVersion(recOn.version, raw: recOn.raw), 6);
      expect(cod4ProtocolFromVersion(recOn.version), 6);
      expect(recOn.toCacheJson()['punkBuster'], isTrue);

      final recOff = fam.parse(
        cod4,
        pkt('infoResponse\n\\hostname\\CoD4X Pub\\mapname\\mp_strike\\clients\\12\\sv_maxclients\\32\\protocol\\21\\sv_punkbuster\\0\n'),
        const Endpoint('198.51.100.11', 28960),
        20,
      )!;
      expect(recOff.proto, 0);
      expect(recOff.punkBuster, isFalse);
      expect(cod4ProtocolFromVersion(recOff.version), 21);

      final recUnknown = fam.parse(
        cod4,
        pkt('statusResponse\n\\sv_hostname\\No PB Key\\mapname\\mp_backlot\\sv_maxclients\\24\\protocol\\6\n'),
        const Endpoint('198.51.100.12', 28960),
        30,
      )!;
      expect(recUnknown.punkBuster, isNull);
      expect(recUnknown.toCacheJson().containsKey('punkBuster'), isFalse);
    });
  });

  group('CoD4 JoinFlow narrowing and pre-launch diagnostics', () {
    const stockEntry = JoinEntry(
      id: 'cod4-stock',
      title: 'Call of Duty 4 (Stock)',
      exe: r'C:\Games\CoD4Stock\iw3mp.exe',
      gameKey: 'callofduty4',
      launchOptions: '+set com_introPlayed 1',
      direct: true,
    );
    const cod4xEntry = JoinEntry(
      id: 'cod4-x',
      title: 'Call of Duty 4 (CoD4X)',
      exe: r'C:\Games\CoD4X\iw3mp.exe',
      gameKey: 'callofduty4',
      launchOptions: '+set com_introPlayed 1',
      direct: true,
    );
    const steamStockEntry = JoinEntry(
      id: 'cod4-steam',
      title: 'Call of Duty 4 (Steam)',
      exe: r'C:\Steam\steamapps\common\Call of Duty 4\iw3mp.exe',
      gameKey: 'callofduty4',
      steamAppId: 7940,
      useSteam: true,
    );

    const stockModernPbInfo = Cod4InstallInfo(
      exeKind: Cod4ExeKind.retail17,
      exeVersion: '1.7',
      gamePbState: Cod4PbState.modern,
    );
    const cod4xActiveInfo = Cod4InstallInfo(
      exeKind: Cod4ExeKind.retail17,
      exeVersion: '1.7',
      hasCod4xShim: true,
      hasCod4xLauncher: true,
      cod4xMaxProtocol: 21,
      cod4xVersion: '21.8',
    );

    test('prefers active CoD4X on P21 and Stock on P6 + PB (even when another entry was remembered)', () async {
      final clock = FakeClock();
      final ui = ScriptUi();
      final launcher = FakeLauncher();
      final settings = <String, String>{'join.pick.Call of Duty 4': stockEntry.id};
      final flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: settings,
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry, cod4xEntry],
        quick: (_) async => null,
        inspectCod4: (e) => e.id == cod4xEntry.id ? cod4xActiveInfo : stockModernPbInfo,
      );

      // P21 server picks CoD4X automatically without popping Choose a version or CoD4X warning.
      final out21 = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.20', port: 28960, game: 'Call of Duty 4', version: '21.8 (P21)')),
      );
      expect(out21.kind, 'started');
      expect(out21.entryId, cod4xEntry.id);
      expect(ui.asked, isEmpty);

      // P6 + sv_punkbuster=1 picks Stock 1.7 and transiently injects +set cl_punkbuster 1 without any popup.
      settings['join.pick.Call of Duty 4'] = cod4xEntry.id;
      final outPb = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.21', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)', punkBuster: true)),
      );
      expect(outPb.kind, 'started');
      expect(outPb.entryId, stockEntry.id);
      expect(ui.asked, isEmpty);
      expect(
        launcher.started.last.args,
        ['+set', 'com_introPlayed', '1', '+set', 'cl_punkbuster', '1', '+connect', '198.51.100.21:28960'],
      );
      expect(stockEntry.launchOptions, '+set com_introPlayed 1', reason: 'must never mutate persistent launchOptions');
    });

    test('prompts on confirmed legacy < 1.7 (1.5 vs 1.6) and stays silent on unknown binary', () async {
      final clock = FakeClock();
      final ui = ScriptUi()..remember = (t, b) => ('Cancel', false);
      final launcher = FakeLauncher();
      Cod4InstallInfo currentInfo = const Cod4InstallInfo(exeKind: Cod4ExeKind.legacy, exeVersion: '1.5');
      final flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry],
        quick: (_) async => null,
        inspectCod4: (_) => currentInfo,
      );

      final out15 = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.30', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(out15.kind, 'cancel');
      expect(ui.asked.last, contains('Patch 1.6 and then Patch 1.7'));

      currentInfo = const Cod4InstallInfo(exeKind: Cod4ExeKind.legacy, exeVersion: '1.6');
      final out16 = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.30', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(out16.kind, 'cancel');
      expect(ui.asked.last, contains('Install Activision Patch 1.7'));
      expect(ui.asked.last, isNot(contains('Patch 1.6')));

      // Unknown binary must stay completely silent and launch normally.
      ui.asked.clear();
      currentInfo = const Cod4InstallInfo(exeKind: Cod4ExeKind.unknown);
      final outUnk = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.30', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(outUnk.kind, 'started');
      expect(ui.asked, isEmpty);
    });

    test('prompts on Stock joining P21 (including Steam launches), opens cod4x.ovh, and hooks Stage 5 Install CoD4X', () async {
      final clock = FakeClock();
      final ui = ScriptUi()..remember = (t, b) => ('Open cod4x.ovh', false);
      final launcher = FakeLauncher();
      final history = History();
      var installed = false;
      final flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: history,
        log: JoinLog(),
        entries: const [steamStockEntry],
        quick: (_) async => const QuickAnswer(10, 32, false, version: '21.8 (P21)'),
        inspectCod4: (_) => installed ? cod4xActiveInfo : stockModernPbInfo,
        installCod4x: (e, info) async {
          installed = true;
          return true;
        },
        findSteamExe: () => r'C:\Steam\steam.exe',
      );

      // Even on a Steam entry (which bypasses beforeStart), prompt fires and offers Install CoD4X + Open cod4x.ovh.
      final openOut = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.40', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(openOut.kind, 'url');
      expect(openOut.detail, cod4xDownloadUrl);
      expect(launcher.opened, [cod4xDownloadUrl]);
      expect(history.all, isEmpty, reason: 'opening cod4x.ovh must not record a server join in history');
      expect(ui.asked.last, contains('Install CoD4X'));
      expect(ui.asked.last, contains('Open cod4x.ovh'));

      // Choosing Install CoD4X invokes the Stage 5 hook, re-inspects, and proceeds to launch!
      ui.remember = (t, b) => ('Install CoD4X', false);
      final installOut = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.40', port: 28960, game: 'Call of Duty 4', version: '21.8 (P21)')),
      );
      expect(installed, isTrue);
      expect(installOut.kind, 'steam');
      expect(launcher.started.last.file, r'C:\Steam\steam.exe');
    });

    test('handles P6 PunkBuster warnings (missing, LocalAppData 2007 conflict, CoD4X) and respects explicit user cl_punkbuster', () async {
      final clock = FakeClock();
      final ui = ScriptUi()..remember = (t, b) => ('Cancel', false);
      final launcher = FakeLauncher();
      Cod4InstallInfo info = const Cod4InstallInfo(exeKind: Cod4ExeKind.retail17, exeVersion: '1.7', gamePbState: Cod4PbState.missing);
      final flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry],
        quick: (_) async => const QuickAnswer(8, 24, false, punkBuster: true, version: '1.7 (P6)'),
        inspectCod4: (_) => info,
      );

      // Missing PB warns.
      final outMissing = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.50', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(outMissing.kind, 'cancel');
      expect(ui.asked.last, contains('missing or outdated (2007)'));

      // Conflicting LocalAppData 2007 PB warns specifically about LocalAppData override.
      info = const Cod4InstallInfo(
        exeKind: Cod4ExeKind.retail17,
        exeVersion: '1.7',
        gamePbState: Cod4PbState.modern,
        localAppDataPbState: Cod4PbState.outdated2007,
      );
      final outConflict = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.50', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(outConflict.kind, 'cancel');
      expect(ui.asked.last, contains(r'LocalAppData\PunkBuster\COD4\pb'));

      // CoD4X active on P6 PB server warns about CoD4X / legacymode 1.
      info = cod4xActiveInfo;
      final outCod4xPb = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.50', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(outCod4xPb.kind, 'cancel');
      expect(ui.asked.last, contains('+set legacymode 1'));

      // Explicit user cl_punkbuster override in launchOptions prevents auto-injecting cl_punkbuster 1.
      ui.asked.clear();
      info = stockModernPbInfo;
      flow.entries = [stockEntry.copyWith(launchOptions: '+set com_introPlayed 1 +set cl_punkbuster 0')];
      final outOverride = await clock.run(
        () => flow.connect(const JoinRow(host: '198.51.100.50', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(outOverride.kind, 'started');
      expect(ui.asked, isEmpty);
      expect(launcher.started.last.args.where((a) => a == 'cl_punkbuster').length, 1);
      expect(launcher.started.last.args, contains('0'));
      expect(launcher.started.last.args, isNot(containsAllInOrder(['+set', 'cl_punkbuster', '1'])));
    });

    test('enforces strict invariants: unknown/empty silent on P21 and P6+PB, Steam 1.8 no auto PB, connectArgs override, Linux shim, cod4Proto, and Stage 5 verify', () async {
      final clock = FakeClock();
      final ui = ScriptUi()..remember = (t, b) => ('Cancel', false);
      final launcher = FakeLauncher();

      // 1. Unknown binary or empty-exe Steam stub must stay 100% silent on P21 and P6+PB.
      const unknownInfo = Cod4InstallInfo(exeKind: Cod4ExeKind.unknown);
      final unknownFlow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry],
        quick: (_) async => null,
        inspectCod4: (_) => unknownInfo,
      );
      expect(
        (await clock.run(() => unknownFlow.connect(const JoinRow(host: '198.51.100.60', port: 28960, game: 'Call of Duty 4', version: '21.8 (P21)')))).kind,
        'started',
      );
      expect(
        (await clock.run(() => unknownFlow.connect(const JoinRow(host: '198.51.100.61', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)', punkBuster: true)))).kind,
        'started',
      );
      expect(ui.asked, isEmpty);
      expect(launcher.started.last.args, isNot(contains('cl_punkbuster')));

      // 2. Steam 1.8 with modern PB must NOT auto-inject +set cl_punkbuster 1 (restricted strictly to verified Retail 1.7).
      const steam18ModernPb = Cod4InstallInfo(exeKind: Cod4ExeKind.steam18, exeVersion: '1.8', gamePbState: Cod4PbState.modern);
      final steam18Flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry],
        quick: (_) async => null,
        inspectCod4: (_) => steam18ModernPb,
      );
      expect(
        (await clock.run(() => steam18Flow.connect(const JoinRow(host: '198.51.100.62', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)', punkBuster: true)))).kind,
        'started',
      );
      expect(ui.asked, isEmpty);
      expect(launcher.started.last.args, isNot(contains('cl_punkbuster')));

      // 3. Explicit cl_punkbuster in connectArgs is respected on Retail 1.7 + modern PB.
      const customConnEntry = JoinEntry(
        id: 'c4-conn',
        title: 'Call of Duty 4',
        exe: r'C:\Games\CoD4\iw3mp.exe',
        gameKey: 'callofduty4',
        connectArgs: '+set cl_punkbuster 0 +connect <ADDRPORT>',
        direct: true,
      );
      final connFlow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [customConnEntry],
        quick: (_) async => null,
        inspectCod4: (_) => stockModernPbInfo,
      );
      expect(
        (await clock.run(() => connFlow.connect(const JoinRow(host: '198.51.100.63', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)', punkBuster: true)))).kind,
        'started',
      );
      expect(launcher.started.last.args.where((a) => a == 'cl_punkbuster').length, 1);

      // 4. Linux CoD4X shim with unknown AppData (localAppData == '') counts as cod4xActive and skips PB auto-injection.
      final linuxFs = MemLibFs()
        ..put('/games/cod4/iw3mp.exe', _fakeIw3mpPe(0xF02C7DE8, 0xE44589FF))
        ..put('/games/cod4/miles32.dll', const [0x4D, 0x5A])
        ..put('/games/cod4/mss32.dll', latin1.encode('MZ...StartLauncher...'));
      final linuxInfo = detectCod4Install(linuxFs, '/games/cod4/iw3mp.exe', localAppData: '');
      expect(linuxInfo.appDataKnown, isFalse);
      expect(linuxInfo.cod4xActive, isTrue);
      expect(linuxInfo.hasModernPb, isFalse);
      expect(linuxInfo.pbMissingOrOutdated, isFalse);

      // 5. Fresh cod4Proto=21 overrides stale display version '1.7 (P6)' via QuickAnswer.
      ui.remember = (t, b) => ('Cancel', false);
      final protoFlow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry],
        quick: (_) async => const QuickAnswer(5, 32, false, version: '1.7 (P6)', cod4Proto: 21),
        inspectCod4: (_) => stockModernPbInfo,
      );
      final staleVerOut = await clock.run(
        () => protoFlow.connect(const JoinRow(host: '198.51.100.64', port: 28960, game: 'Call of Duty 4', version: '1.7 (P6)')),
      );
      expect(staleVerOut.kind, 'cancel');
      expect(ui.asked.last, contains('Protocol 21'));

      // 6. Stage 5 installCod4x hook returning true when post-install re-detection still sees Stock fails cleanly.
      ui.remember = (t, b) => ('Install CoD4X', false);
      final badInstallFlow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [stockEntry],
        quick: (_) async => null,
        inspectCod4: (_) => stockModernPbInfo,
        installCod4x: (_, _) async => true,
      );
      final failOut = await clock.run(
        () => badInstallFlow.connect(const JoinRow(host: '198.51.100.65', port: 28960, game: 'Call of Duty 4', version: '21.8 (P21)')),
      );
      expect(failOut.kind, 'failed');
      expect(failOut.detail, 'CoD4X installation could not be verified.');
    });
  });
}
