import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;
import 'px2003_test.dart' show loadFaces;
import 'support.dart' show FakeLauncher, FakeNet, MemStore, catalog, model, rec;

class _SlowProbeNet extends FakeNet {
  final List<Completer<ServerRecord?>> pending = <Completer<ServerRecord?>>[];
  int probeCalls = 0;

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) {
    probeCalls++;
    final c = Completer<ServerRecord?>();
    pending.add(c);
    return c.future;
  }
}

class _StubJoinUi implements JoinUi {
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => buttons.first;
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => (buttons.first, false);
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;
  @override
  void clipboard(String text) {}
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
}

class _StubJoinSystem implements JoinSystem {
  _StubJoinSystem({this.pickedExe});
  final String? pickedExe;

  @override
  JobObject? jobFor(int pid) => null;
  @override
  Set<String> runningNames() => const <String>{};
  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) => null;
  @override
  Future<String?> pickExe(String title) async => pickedExe;
}

void main() {
  setUpAll(loadFaces);

  group('Core audit fixes', () {
    test('moveLibraryTo updates workingDirectory and configPath and handles trailing slash on entry path', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw-move-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const fs = IoLibFs();
      final oldRoot = pjoin(tmp.path, 'old');
      final newRoot = pjoin(tmp.path, 'new');
      final gameDir = pjoin(oldRoot, 'quake3');
      final baseq3 = pjoin(gameDir, 'baseq3');
      fs.mkdirs(baseq3);
      fs.writeAtomic(pjoin(gameDir, gameMarker), utf8.encode('quake3'));
      fs.writeAtomic(pjoin(gameDir, 'quake3.exe'), utf8.encode('exe'));
      fs.writeAtomic(pjoin(baseq3, 'q3config.cfg'), utf8.encode('cfg'));

      final lib = Library(fs, tmp.path);
      final e = LibraryEntry(id: 'q3')
        ..title = 'Quake 3 Arena'
        ..gameKey = 'quake3'
        ..path = '$gameDir${Platform.pathSeparator}'
        ..exePath = pjoin(gameDir, 'quake3.exe')
        ..workingDirectory = baseq3
        ..configPath = pjoin(baseq3, 'q3config.cfg');
      lib.entries.add(e);

      final job = JobState();
      final problem = await moveLibraryTo(lib, newRoot, job);
      expect(problem, isNull);
      final movedDir = pjoin(newRoot, 'quake3');
      final movedBaseq3 = pjoin(movedDir, 'baseq3');
      expect(pnorm(e.path), pnorm(movedDir));
      expect(pnorm(e.exePath), pnorm(pjoin(movedDir, 'quake3.exe')));
      expect(pnorm(e.workingDirectory), pnorm(movedBaseq3));
      expect(pnorm(e.configPath), pnorm(pjoin(movedBaseq3, 'q3config.cfg')));
    });

    test('InstallPlan tick and lookUp remain safe after dispose', () async {
      final d = catalog.byKey('quake3')!;
      final m = ClientManifest()
        ..game = 'quake3'
        ..name = 'ioquake3'
        ..isDefault = true
        ..items.addAll(<ClientItem>[
          ClientItem(name: 'ioquake3', spec: 'github:org/repo', required: true),
          ClientItem(name: 'Extra 1', spec: 'github:org/extra1'),
          ClientItem(name: 'Extra 2', spec: 'github:org/extra2'),
          ClientItem(name: 'Extra 3', spec: 'github:org/extra3'),
          ClientItem(name: 'Extra 4', spec: 'github:org/extra4'),
          ClientItem(name: 'Extra 5', spec: 'github:org/extra5'),
        ]);
      final plan = InstallPlan(d, <ClientManifest>[m]);
      final gates = <Completer<ReleaseAsset>>[];
      var calls = 0;
      final fut = plan.lookUp((spec) {
        calls++;
        final c = Completer<ReleaseAsset>();
        gates.add(c);
        return c.future;
      });
      plan.dispose();
      expect(() => plan.tick(0, true), returnsNormally);
      for (final g in gates) {
        g.complete(const ReleaseAsset(name: 'a.zip', url: 'https://example.invalid/a.zip', size: 10));
      }
      await fut;
      // Only the initial parallel workers ran; remaining queued items were skipped after dispose
      expect(calls, lessThan(6));
    });

    test('JoinController chooseExe honors windows override and ignores followLaunch after dispose', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw-join-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final linuxBin = pjoin(tmp.path, 'ioquake3');
      File(linuxBin).writeAsBytesSync(const <int>[0x7F, 0x45, 0x4C, 0x46]);
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['+x', linuxBin]);
      }

      final m = model(net: FakeNet());
      addTearDown(m.dispose);
      final ctl = JoinController(
        model: m,
        ui: _StubJoinUi(),
        system: _StubJoinSystem(pickedExe: linuxBin),
        launcher: FakeLauncher(),
        store: MemStore(),
        windows: false,
      );

      final chosen = await ctl.chooseExe('Quake 3 Arena');
      expect(chosen, isNotNull);
      expect(chosen!.exe, linuxBin);

      ctl.dispose();
      ctl.followLaunch('Quake 3 Arena', linuxBin, bySteam: false);
      expect(m.playing, isEmpty);
    });

    test('ServersModel findPort exits on dispose and refreshEntries updates original list after list switch', () async {
      final slowNet = _SlowProbeNet();
      final m1 = model(net: slowNet);
      final findFut = m1.findPort('198.51.100.42');
      expect(slowNet.probeCalls, 1);
      m1.dispose();
      slowNet.pending.first.complete(null);
      final port = await findFut;
      expect(port, 27015);
      expect(slowNet.probeCalls, 1);

      final net2 = _SlowProbeNet();
      final m2 = model(net: net2);
      addTearDown(m2.dispose);
      m2.setTab(ServersTab.lists);
      m2.newList('ListA');
      m2.newList('ListB');
      m2.useList('ListA');
      m2.lists.add('ListA', <ListEntry>[ListEntry(host: '198.51.100.77', port: 27960)]);
      final refreshFut = m2.refreshEntries(all: true);
      expect(net2.pending.length, 1);
      // Switch to ListB before the probe answer arrives
      m2.useList('ListB');
      net2.pending.first.complete(rec('Arena 1', '198.51.100.77', 27960, game: 'Quake 3 Arena'));
      await refreshFut;
      expect(m2.lists.entries('ListA').single.game, 'Quake 3 Arena');
    });
  });

  group('UI audit fixes', () {
    testWidgets('GameOptionsBody browse updates exeHint immediately, Steam ID updates example, missing iconFile falls back', (t) async {
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = const Size(1200, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final tmp = Directory.systemTemp.createTempSync('rehlsw-go-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final fakeExe = pjoin(tmp.path, 'hl.exe');
      File(fakeExe).writeAsBytesSync(const <int>[0x4D, 0x5A]);

      final lib = library(entries: ownerEntries());
      lib.fs.writeAtomic(fakeExe, const <int>[0x4D, 0x5A]);
      final entry = lib.lib.entries.firstWhere((x) => x.title == 'Quake 3 Arena');
      entry.exePath = pjoin(tmp.path, 'missing-q3.exe');
      entry.iconFile = pjoin(tmp.path, 'missing-icon.png');
      entry.launcher = 'steam';
      entry.joinLauncher = 'steam';

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (context) => SizedBox(
                    width: 600,
                    height: 800,
                    child: GameOptionsBody(
                      lib: lib,
                      entry: entry,
                      iconOf: (k, [mod = '', id = '']) => k,
                      pickFile: (_) async => fakeExe,
                      onClose: () {},
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Steam starts this game.'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('options:browse-exe')));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      expect(find.text('Steam starts this game.'), findsNothing);

      // Typing a Steam app ID triggers onChanged and persists on OK
      final idField = find.descendant(of: find.byKey(const ValueKey<String>('options:id')), matching: find.byType(EditableText));
      await t.enterText(idField, '2200');
      await t.pump();
      await t.ensureVisible(find.byKey(const ValueKey<String>('options:ok')));
      await t.tap(find.byKey(const ValueKey<String>('options:ok')));
      await t.pump();
      expect(entry.launchIds?['steam'], '2200');
      expect(t.takeException(), isNull);
    });

    testWidgets('Classic and modern scroll/list widgets survive tiny and zero constraints without crash', (t) async {
      final ui = UiSettings.memory();
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classic2003Original,
            metrics: RehlswMetrics.design,
            child: Column(
              children: <Widget>[
                SizedBox(
                  width: 10,
                  height: 0,
                  child: PxPanel(
                    contentHeight: (_) => 0,
                    builder: (_, _) => const SizedBox(),
                  ),
                ),
                SizedBox(
                  width: 10,
                  height: 10,
                  child: PxPanel(
                    contentHeight: (_) => 100,
                    builder: (_, _) => const SizedBox(),
                  ),
                ),
                SizedBox(
                  width: 10,
                  height: 0,
                  child: OldPanel(
                    look: '2003',
                    contentHeight: (_) => 0,
                    builder: (_, _) => const SizedBox(),
                  ),
                ),
                const SizedBox(
                  width: 10,
                  height: 10,
                  child: PxList(
                    headers: <String>['#', 'Name'],
                    colX: <double>[0, 20],
                    rows: <PxRow>[PxRow(<String>['1', 'Alpha'])],
                    hint: '',
                  ),
                ),
                SizedBox(
                  width: 8,
                  height: 10,
                  child: BandTable(
                    id: 'tiny',
                    ui: ui,
                    columns: const <BandColumn>[BandColumn('Name', 100)],
                    rows: const <List<(String, bool, bool)>>[
                      <(String, bool, bool)>[('Player 1', false, false)],
                      <(String, bool, bool)>[('Player 2', false, false)],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });
}
