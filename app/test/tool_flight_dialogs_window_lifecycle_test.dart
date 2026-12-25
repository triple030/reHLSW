import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'skins_support.dart' show faces;
import 'support.dart';

class _ControlledDetailsNet extends FakeNet {
  _ControlledDetailsNet(this._liveHandler, {super.internet});

  final Future<LiveResult> Function(GameDef game, String host, int port, int queryPort) _liveHandler;

  @override
  Future<LiveResult> live(GameDef game, String host, int port, int queryPort) =>
      _liveHandler(game, host, port, queryPort);
}

Future<BuildContext> _overlayHost(WidgetTester t, {Size size = const Size(900, 700)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: RehlswColors.dark,
        metrics: RehlswMetrics.design,
        text: RehlswTextStyles(RehlswMetrics.design),
        child: Overlay(
          initialEntries: <OverlayEntry>[
            OverlayEntry(
              builder: (c) {
                ctx = c;
                return const SizedBox.expand();
              },
            ),
          ],
        ),
      ),
    ),
  );
  return ctx;
}

void main() {
  group('DetailsController refresh race and reHLDSWON propagation', () {
    test('failed stale refresh after switching rows does not corrupt new selection', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final firstGate = Completer<LiveResult>();
      final secondGate = Completer<LiveResult>();
      var calls = 0;
      final net = _ControlledDetailsNet(
        (game, host, port, queryPort) {
          calls++;
          return calls == 1 ? firstGate.future : secondGate.future;
        },
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            rec('Server A', '203.0.113.10', 27960, game: q3),
            rec('Server B', '203.0.113.11', 27960, game: q3),
          ],
        },
      );
      final m = model(net: net);
      m.chooseGame(q3);
      await Future<void>.delayed(Duration.zero);
      final r1 = m.view[0];
      final r2 = m.view[1];
      final ctl = DetailsController(m);
      addTearDown(ctl.dispose);

      m.select(r1);
      ctl.follow(true);
      expect(ctl.asking, isTrue);

      m.select(r2);
      ctl.follow(true);
      expect(identical(ctl.row, r2), isTrue);
      expect(ctl.asking, isTrue);
      expect(ctl.tried, isFalse);

      // First request fails after switching to r2: must not mark r2 tried or clear asking.
      firstGate.completeError(StateError('socket error'));
      await Future<void>.delayed(Duration.zero);
      expect(ctl.asking, isTrue);
      expect(ctl.tried, isFalse);

      // Second request succeeds with reHLDSWON info on LiveResult: propagates to r2.
      const won = RehldsWonInfo(
        engineVersion: '1.1',
        protocols: <int>[48, 46],
        clients: <String>['cs13'],
        baseVersion: 'Counter-Strike 1.3',
      );
      final res2 = LiveResult()
        ..info = rec('Server B', '203.0.113.11', 27960, game: q3)
        ..rehldsWon = won;
      secondGate.complete(res2);
      await Future<void>.delayed(Duration.zero);
      expect(ctl.asking, isFalse);
      expect(ctl.tried, isTrue);
      expect(ctl.answered, isTrue);
      expect(r2.rec.rehldsWon?.baseVersion, 'Counter-Strike 1.3');
      expect(r2.rec.rehldsWon?.isCrossplay, isTrue);
    });
  });

  group('Settings Masters Steam Web API key button with active filter', () {
    test('selectMasterByKey selects steam:all and clears hiding filter', () {
      final ui = UiSettings(plat.Settings());
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);

      ctl.setMasterFilter('half-life');
      expect(ctl.filteredMasterGames.any((g) => g.isSteamAll), isFalse);
      expect(ctl.selectMasterByKey('steam:all'), isTrue);
      expect(ctl.selectedMaster.isSteamAll, isTrue);
      expect(ctl.masterFilter, isEmpty);
    });

    testWidgets('clicking Steam Web API key button works while Filter games is active', (t) async {
      final m = model(net: q3Net());
      final ui = UiSettings(m.settings);
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user')
        ..tab = SettingsTab.masters;
      addTearDown(ctl.dispose);

      t.view.physicalSize = const Size(920, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            metrics: RehlswMetrics.design,
            text: RehlswTextStyles(RehlswMetrics.design),
            child: SettingsWindow(ctl: ctl, iconOf: (_) => '', onClose: () {}),
          ),
        ),
      );

      final valveGame = ctl.filteredMasterGames.firstWhere((g) => g.def != null && g.def!.onlineSource.startsWith('valve:'));
      ctl
        ..selectMasterGame(valveGame)
        ..setMasterFilter(valveGame.name);
      await t.pump();
      expect(ctl.filteredMasterGames.any((g) => g.isSteamAll), isFalse);

      await t.tap(find.byKey(const ValueKey<String>('settings:masters-steam-key')));
      await t.pump();
      expect(ctl.selectedMaster.isSteamAll, isTrue);
      expect(ctl.masterFilter, isEmpty);
    });
  });

  group('RconBandOld _OldTable with Quake ^1 red text', () {
    testWidgets('renders ^1 player names in 2003 Original without paint-phase context error', (t) async {
      await faces(t);
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', '2003')
        ..set('ui.theme', '2003 Original');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      m.select(m.view[1]);
      final ui = UiSettings(m.settings)..setRcon(true);
      final store = MemStore();
      await pumpApp(
        t,
        m,
        ui: ui,
        store: store,
        rconOpen: (host, port, pw, set, {String user = ''}) {
          final link = FakeRcon(pw, set.protocol)
            ..statusText =
                'map: q3dm17\nnum score ping name            lastmsg address               qport rate\n'
                '  0    10   25 ^1RedPlayer^7       0 203.0.113.41:27960     1234 25000\n';
          return link;
        },
        size: const Size(1080, 886),
      );
      await t.pump();
      await t.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
      await t.tap(find.byKey(const ValueKey<String>('rcon:connect')));
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('rcon-tab:Players')));
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('Dialog safety: showPreparing error, showRedist cancel, viewport shrink resize', () {
    testWidgets('showPreparing resolves false when until fails', (t) async {
      final ctx = await _overlayHost(t);
      final fail = Completer<void>();
      final future = showPreparing(ctx, 'Quake 3', until: fail.future);
      await t.pump();
      fail.completeError(StateError('boom'));
      await t.pump();
      expect(await future, isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('showRedist cancels in-flight install cleanly when Cancel is clicked', (t) async {
      final ctx = await _overlayHost(t);
      final gate = Completer<String?>();
      var cancelSeen = false;
      final item = RedistEntry(
        key: 'vc',
        name: 'VC Runtime',
        url: 'https://example.invalid/vc.exe',
        sha256: '0' * 64,
        size: 1024,
        signer: 'Microsoft',
        check: const <String>[],
      );
      final future = showRedist(
        ctx,
        'Half-Life',
        <RedistEntry>[item],
        install: (e, onProg, cancel) {
          cancel.then((_) => cancelSeen = true);
          return gate.future;
        },
        remember: (_) {},
      );
      await t.pump();
      await t.tap(find.text('Install'));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pump();
      expect(cancelSeen, isTrue);
      gate.complete(null);
      await t.pump();
      expect(await future, 'cancel');
      expect(t.takeException(), isNull);
    });

    testWidgets('resizable overlay dialog survives viewport shrinking during drag', (t) async {
      final ctx = await _overlayHost(t, size: const Size(900, 700));
      late void Function([void]) closeDialog;
      final future = showWindowDialog<void>(
        ctx,
        name: 'shrink-test',
        width: 600,
        height: 450,
        minSize: const Size(480, 360),
        title: 'Resizable',
        body: (_, close) {
          closeDialog = close;
          return const SizedBox.expand();
        },
      );
      await t.pump();

      final rightHandle = find.byKey(const ValueKey<String>('dialog-resize:e'));
      expect(rightHandle, findsOneWidget);
      final start = t.getCenter(rightHandle);
      final g = await t.startGesture(start, kind: PointerDeviceKind.mouse);
      await t.pump();

      // Shrink viewport below initial dialog bounds mid-drag.
      t.view.physicalSize = const Size(300, 250);
      await t.pump();
      await g.moveBy(const Offset(-20, 0));
      await t.pump();
      await g.up();
      await t.pump();

      expect(t.takeException(), isNull);
      closeDialog();
      await t.pump();
      await future;
    });
  });

  group('WindowViews and WindowFrame lifecycle cleanup', () {
    test('WindowViews._forget clears NativeWindow callbacks and runs dialogGone for dialog views', () {
      final v = WindowViews.instance;
      addTearDown(() => v.viewsAre(const <int>[]));
      final w = NativeWindow.view(9123);
      var movedCalled = false;
      var dialogEnded = false;
      w.onMoved = (_, _) => movedCalled = true;
      final kind = v.addDialog((_) async {}, end: () => dialogEnded = true);
      v.opened(9123, kind);
      v.viewsAre(const <int>[9123]);
      v.viewsAre(const <int>[]);
      expect(w.onMoved, isNull);
      expect(movedCalled, isFalse);
      expect(dialogEnded, isTrue);
    });

    testWidgets('WindowFrame swaps minListen cleanly and disposes without error', (t) async {
      final n1 = ValueNotifier<int>(0);
      final n2 = ValueNotifier<int>(0);
      addTearDown(() {
        n1.dispose();
        n2.dispose();
      });
      Widget buildFrame(ValueNotifier<int> listen) => Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          metrics: RehlswMetrics.design,
          text: RehlswTextStyles(RehlswMetrics.design),
          child: WindowFrame(minListen: listen, child: const SizedBox.expand()),
        ),
      );
      await t.pumpWidget(buildFrame(n1));
      await t.pumpWidget(buildFrame(n2));
      n1.value++;
      n2.value++;
      await t.pump();
      await t.pumpWidget(const SizedBox());
      expect(t.takeException(), isNull);
    });
  });
}
