import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/servers/details_tables.dart';
import 'package:rehlsw/ui/servers/fake_player_fade.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show FilteredPlayers, PlayerInfo, VerificationPhase;

PlayerCells _cell(String name, int score, {bool isFake = false}) => PlayerCells(
  name,
  '$score',
  '10:00',
  '25',
  stableKey: name,
  isFake: isFake,
);

void main() {
  tearDown(() => UiSettings.reduceMotion = false);

  group('FakePlayerFadeTracker curves and state machine', () {
    test('holdDuration is 260ms, collapse is 460ms, total is 720ms, and curves shrink monotonically', () {
      expect(FakePlayerFadeTracker.holdDuration, const Duration(milliseconds: 260));
      expect(FakePlayerFadeTracker.fadeDuration, const Duration(milliseconds: 460));
      expect(FakePlayerFadeTracker.totalDuration, const Duration(milliseconds: 720));

      for (final ms in const <int>[0, 100, 200, 259, 260]) {
        final age = Duration(milliseconds: ms);
        expect(FakePlayerFadeTracker.opacityFor(age), 1.0, reason: 'opacity at ${ms}ms');
        expect(FakePlayerFadeTracker.heightFactorFor(age), 1.0, reason: 'heightFactor at ${ms}ms');
      }

      var prevOp = 1.0;
      var prevHf = 1.0;
      for (var ms = 270; ms <= 710; ms += 10) {
        final age = Duration(milliseconds: ms);
        final op = FakePlayerFadeTracker.opacityFor(age);
        final hf = FakePlayerFadeTracker.heightFactorFor(age);
        expect(op, lessThan(prevOp), reason: 'opacity must strictly decrease at ${ms}ms');
        expect(hf, lessThan(prevHf), reason: 'heightFactor must strictly decrease at ${ms}ms');
        expect(op, greaterThan(0.0));
        expect(hf, greaterThan(0.0));
        prevOp = op;
        prevHf = hf;
      }

      // Opacity follows quadratic (1 - t)^2 ahead of cubic ease-in-out height collapse.
      const mid = Duration(milliseconds: 490);
      expect(FakePlayerFadeTracker.opacityFor(mid), closeTo(0.25, 0.01));
      expect(FakePlayerFadeTracker.heightFactorFor(mid), closeTo(0.5, 0.01));

      expect(FakePlayerFadeTracker.opacityFor(const Duration(milliseconds: 720)), 0.0);
      expect(FakePlayerFadeTracker.heightFactorFor(const Duration(milliseconds: 720)), 0.0);
      expect(FakePlayerFadeTracker.opacityFor(const Duration(milliseconds: 1000)), 0.0);
      expect(FakePlayerFadeTracker.heightFactorFor(const Duration(milliseconds: 1000)), 0.0);
    });

    testWidgets('suppresses rebuilds during static hold, preserves visual order across unequal scores, and cancels cleanly', (tester) async {
      var ticks = 0;
      final tracker = FakePlayerFadeTracker(vsync: tester, onTick: () => ticks++);
      addTearDown(tracker.dispose);

      final f1 = _cell('FakeA', 10);
      final r1 = _cell('RealB', 50);
      final f2 = _cell('FakeC', 99);
      final r2 = _cell('RealD', 20);

      // Initial visible list in stabilized non-score order [FakeA(10), RealB(50), FakeC(99), RealD(20)].
      final init = tracker.sync(
        serverKey: 'srv1',
        animate: true,
        visibleCells: <PlayerCells>[f1, r1, f2, r2],
        hiddenCells: const <PlayerCells>[],
      );
      expect(init.map((e) => e.cell.name).toList(), <String>['FakeA', 'RealB', 'FakeC', 'RealD']);
      expect(tracker.isAnimating, isFalse);

      // FakeA and FakeC become hidden: visual order stays [FakeA, RealB, FakeC, RealD] with ZERO vertical teleport!
      final atStart = tracker.sync(
        serverKey: 'srv1',
        animate: true,
        visibleCells: <PlayerCells>[r1, r2],
        hiddenCells: <PlayerCells>[f1, f2],
      );
      expect(tracker.isAnimating, isTrue);
      expect(tracker.isFiltering, isTrue);
      expect(atStart.map((e) => e.cell.name).toList(), <String>['FakeA', 'RealB', 'FakeC', 'RealD']);
      expect(atStart.map((e) => e.exiting).toList(), <bool>[true, false, true, false]);
      expect(atStart[0].opacity, 1.0);
      expect(atStart[0].heightFactor, 1.0);

      // Establish t=0 frame for the newly started ticker, then verify 0 rebuilds during 240ms static hold.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 120));
      expect(ticks, 0);

      // Past 260ms hold: collapse ticks fire and shrink both opacity and heightFactor smoothly.
      await tester.pump(const Duration(milliseconds: 250)); // 490ms total
      expect(ticks, greaterThan(0));
      final mid = tracker.sync(
        serverKey: 'srv1',
        animate: true,
        visibleCells: <PlayerCells>[r1, r2],
        hiddenCells: <PlayerCells>[f1, f2],
      );
      expect(mid[0].opacity, closeTo(0.25, 0.08));
      expect(mid[0].heightFactor, closeTo(0.5, 0.08));

      // Re-enabling / toggle OFF (animate: false) cancels immediately.
      final cancelled = tracker.sync(
        serverKey: 'srv1',
        animate: false,
        visibleCells: <PlayerCells>[f1.asFake(), r1, f2.asFake(), r2],
        hiddenCells: const <PlayerCells>[],
      );
      expect(tracker.isAnimating, isFalse);
      expect(cancelled.every((e) => !e.exiting && e.opacity == 1.0 && e.heightFactor == 1.0), isTrue);

      // Start again and cancel via server switch.
      tracker.sync(
        serverKey: 'srv1',
        animate: true,
        visibleCells: <PlayerCells>[r1, r2],
        hiddenCells: <PlayerCells>[f1, f2],
      );
      expect(tracker.isAnimating, isTrue);
      final switched = tracker.sync(
        serverKey: 'srv2',
        animate: true,
        visibleCells: <PlayerCells>[r1],
        hiddenCells: const <PlayerCells>[],
      );
      expect(tracker.isAnimating, isFalse);
      expect(switched.map((e) => e.cell.name).toList(), <String>['RealB']);
    });

    testWidgets('canAnimate works under Windows SPI_GETCLIENTAREAANIMATION=0 (UiSettings.reduceMotion=true) and MinAnimate=0 while honoring Flutter MediaQuery.reduceMotion', (tester) async {
      bool? canDefault;
      bool? canDisabled;
      bool? canMediaReduce;
      bool? canWin32AnimOff;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) {
              canDefault = FakePlayerFadeTracker.canAnimate(ctx);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(canDefault, isTrue);

      // Windows MinAnimate=0 sets MediaQuery.disableAnimations = true; fake-player fade must still run!
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (ctx) {
                canDisabled = FakePlayerFadeTracker.canAnimate(ctx);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(canDisabled, isTrue);

      // Windows SPI_GETCLIENTAREAANIMATION=0 sets UiSettings.reduceMotion = true; local fade & spinner MUST still run!
      UiSettings.reduceMotion = true;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: false, reduceMotion: false),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (ctx) {
                canWin32AnimOff = FakePlayerFadeTracker.canAnimate(ctx);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(canWin32AnimOff, isTrue);

      // Explicit Flutter accessibility reduceMotion=true disables animation cleanly.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(reduceMotion: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (ctx) {
                canMediaReduce = FakePlayerFadeTracker.canAnimate(ctx);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(canMediaReduce, isFalse);
    });

    testWidgets('uses neutral exits (no (fake) suffix) for unverified missing rows at proof while labeling confirmed ghosts (fake)', (tester) async {
      final tracker = FakePlayerFadeTracker(vsync: tester, onTick: () {});
      addTearDown(tracker.dispose);

      final tailGhost = _cell('TailGhost', 25);
      final realLeaving = _cell('RealDeparting', 15);
      final realStay = _cell('RealStay', 10);

      tracker.sync(
        serverKey: 'srv-neutral',
        animate: true,
        visibleCells: <PlayerCells>[tailGhost, realLeaving, realStay],
        hiddenCells: const <PlayerCells>[],
      );

      // On proof transition (allowNeutralExits: true): TailGhost exits as fake (isFake=true),
      // while RealDeparting exits neutrally (exiting=true, isFake=false -> NO "(fake)" suffix!).
      final after = tracker.sync(
        serverKey: 'srv-neutral',
        animate: true,
        visibleCells: <PlayerCells>[realStay],
        hiddenCells: const <PlayerCells>[],
        knownGhostNames: const <String>{'TailGhost'},
        allowNeutralExits: true,
      );
      expect(tracker.isAnimating, isTrue);
      expect(tracker.isFiltering, isTrue);
      final exiting = after.where((r) => r.exiting).toList();
      expect(exiting.map((r) => (r.cell.name, r.cell.isFake)).toList(), <(String, bool)>[
        ('TailGhost', true),
        ('RealDeparting', false),
      ]);
      tracker.clear();
    });

    testWidgets('fades proven ghosts that vanish on a variable tail without marking departing real players as fake, and preserves fades across bridge', (tester) async {
      final tracker = FakePlayerFadeTracker(vsync: tester, onTick: () {});
      addTearDown(tracker.dispose);

      final tailGhost = _cell('TailGhost', 25);
      final realLeaving = _cell('RealDeparting', 15);
      final realStay = _cell('RealStay', 10);

      tracker.sync(
        serverKey: 'srv-tail',
        animate: true,
        visibleCells: <PlayerCells>[tailGhost, realLeaving, realStay],
        hiddenCells: const <PlayerCells>[],
      );

      // Both TailGhost (known ghost dropped off variable tail) and RealDeparting leave on this tick:
      // ONLY TailGhost fades out as (fake); RealDeparting must NOT be labeled fake!
      final after = tracker.sync(
        serverKey: 'srv-tail',
        animate: true,
        visibleCells: <PlayerCells>[realStay],
        hiddenCells: const <PlayerCells>[],
        knownGhostNames: const <String>{'TailGhost'},
      );
      expect(tracker.isAnimating, isTrue);
      expect(after.where((r) => r.exiting).map((r) => r.cell.name).toList(), <String>['TailGhost']);
      expect(after.any((r) => r.cell.name == 'RealDeparting'), isFalse);

      // Transient bridge tick (animate: false, preserveExiting: true) keeps in-flight fade alive!
      final duringBridge = tracker.sync(
        serverKey: 'srv-tail',
        animate: false,
        preserveExiting: true,
        visibleCells: <PlayerCells>[realStay],
        hiddenCells: const <PlayerCells>[],
      );
      expect(tracker.isAnimating, isTrue);
      expect(duringBridge.where((r) => r.exiting).map((r) => r.cell.name).toList(), <String>['TailGhost']);
      tracker.clear();
    });

    testWidgets('RC4: unconsumed neutral exit on 0-exit proof tick, neutral-only hold release without fake claim, and proven hidden==0 contraction', (tester) async {
      final tracker = FakePlayerFadeTracker(vsync: tester, onTick: () {});
      addTearDown(tracker.dispose);

      final r1 = _cell('RealA', 20);
      final gOld = _cell('OldVisibleGhost', 15);
      final gNew = _cell('BrandNewArrivalGhost', 12);

      // Initial visible rows before proof: [RealA, OldVisibleGhost].
      tracker.sync(
        serverKey: 'srv-rc4',
        animate: true,
        visibleCells: <PlayerCells>[r1, gOld],
        hiddenCells: const <PlayerCells>[],
      );

      // Proof tick 1: hidden > 0, but ONLY brand-new never-visible arrival is hidden -> 0 exits!
      // _prevAllowedNeutral MUST NOT be consumed on this 0-exit tick.
      final tick1 = tracker.sync(
        serverKey: 'srv-rc4',
        animate: true,
        visibleCells: <PlayerCells>[r1, gOld],
        hiddenCells: <PlayerCells>[gNew],
        allowNeutralExits: true,
        provenFiltering: true,
      );
      expect(tracker.isAnimating, isFalse);
      expect(tick1.where((r) => r.exiting), isEmpty);

      // Proof tick 2: OldVisibleGhost vanishes on a temporary hidden==0 variable-tail contraction!
      // Because tick 1 did not consume neutral eligibility, OldVisibleGhost fades cleanly.
      final tick2 = tracker.sync(
        serverKey: 'srv-rc4',
        animate: true,
        visibleCells: <PlayerCells>[r1],
        hiddenCells: const <PlayerCells>[],
        allowNeutralExits: true,
        provenFiltering: true,
      );
      expect(tracker.isAnimating, isTrue);
      expect(tracker.isFiltering, isTrue);
      expect(tick2.where((r) => r.exiting).map((r) => r.cell.name).toList(), <String>['OldVisibleGhost']);
      tracker.clear();

      // Subsequent proven hidden==0 variable-tail contraction fades neutrally WITHOUT re-showing filtering banner.
      final r2 = _cell('TailDrop', 10);
      tracker.sync(
        serverKey: 'srv-rc4-c',
        animate: true,
        visibleCells: <PlayerCells>[r1, r2],
        hiddenCells: const <PlayerCells>[],
        allowNeutralExits: true,
        provenFiltering: true,
      );
      final contracted = tracker.sync(
        serverKey: 'srv-rc4-c',
        animate: true,
        visibleCells: <PlayerCells>[r1],
        hiddenCells: const <PlayerCells>[],
        allowNeutralExits: true,
        provenFiltering: true,
      );
      expect(tracker.isAnimating, isTrue);
      expect(tracker.isFiltering, isFalse, reason: 'post-proof hidden==0 contraction must not claim filtering');
      expect(contracted.where((r) => r.exiting).map((r) => (r.cell.name, r.cell.isFake)).toList(), <(String, bool)>[
        ('TailDrop', false),
      ]);
      tracker.clear();

      // Pre-proof hold expiry without proof (neutralReleaseGen bumped, allowNeutralExits == false):
      // collapses smoothly with proofExit == false (isAnimating == true, isFiltering == false, no "(fake)").
      tracker.sync(
        serverKey: 'srv-rc4-hold',
        animate: true,
        visibleCells: <PlayerCells>[r1, r2],
        hiddenCells: const <PlayerCells>[],
        neutralReleaseGen: 0,
      );
      final released = tracker.sync(
        serverKey: 'srv-rc4-hold',
        animate: true,
        visibleCells: <PlayerCells>[r1],
        hiddenCells: const <PlayerCells>[],
        neutralReleaseGen: 1,
      );
      expect(tracker.isAnimating, isTrue);
      expect(tracker.isFiltering, isFalse, reason: 'neutral hold-expiry release must never show Fake players detected, filtering...');
      expect(released.where((r) => r.exiting).map((r) => (r.cell.name, r.cell.isFake)).toList(), <(String, bool)>[
        ('TailDrop', false),
      ]);
      tracker.clear();
    });
  });

  group('BandTable smooth row collapse and interaction guards', () {
    Widget wrapTable(Widget child, {double width = 360, double height = 180}) => Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: RehlswColors.dark,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, height: height, child: child),
        ),
      ),
    );

    testWidgets('collapsing rows shrink smoothly without blank gap, stay non-interactive, and skip Ctrl+A/arrow selection', (tester) async {
      final ui = UiSettings.memory();
      addTearDown(ui.dispose);
      const cols = <BandColumn>[
        BandColumn('Name', 160, fitMax: 240),
        BandColumn('Score', 60, right: true, sorted: true),
      ];
      final rows = <List<(String, bool, bool)>>[
        const <(String, bool, bool)>[('Ghost1', true, false), ('20', true, false)],
        const <(String, bool, bool)>[('Ghost2', true, false), ('19', true, false)],
        const <(String, bool, bool)>[('RealOne', false, false), ('10', false, false)],
        const <(String, bool, bool)>[('RealTwo', false, false), ('5', false, false)],
      ];
      final keys = <String>['Ghost1', 'Ghost2', 'RealOne', 'RealTwo'];
      final suffixes = <String?>[fakePlayerSuffix, fakePlayerSuffix, null, null];

      Future<void> pumpFrame(double hf, double op) async {
        await tester.pumpWidget(
          wrapTable(
            BandTable(
              key: const ValueKey<String>('t:players'),
              id: 'players',
              ui: ui,
              columns: cols,
              rows: rows,
              rowKeys: keys,
              rowSuffixes: suffixes,
              rowExits: <BandRowExit?>[
                (opacity: op, heightFactor: hf),
                (opacity: op, heightFactor: hf),
                null,
                null,
              ],
            ),
          ),
        );
        await tester.pump();
      }

      await pumpFrame(1.0, 1.0);
      final topAtFull = tester.getTopLeft(find.text('RealOne')).dy;
      final ghostBoxFull = tester.getRect(find.ancestor(of: find.text('Ghost1 (fake)'), matching: find.byType(IgnorePointer)).first);
      expect(ghostBoxFull.height, closeTo(17.0, 1.0));

      // Clicking an exiting row must not select it.
      await tester.tap(find.text('Ghost1 (fake)'), warnIfMissed: false);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('band-sel:players:Ghost1')), findsNothing);

      // Clicking a real row selects it; arrow-up skips exiting rows; Ctrl+A selects only live rows.
      await tester.tap(find.text('RealOne'));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('band-sel:players:RealOne')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('band-sel:players:Ghost2')), findsNothing);
      expect(find.byKey(const ValueKey<String>('band-sel:players:RealOne')), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('band-sel:players:Ghost1')), findsNothing);
      expect(find.byKey(const ValueKey<String>('band-sel:players:Ghost2')), findsNothing);
      expect(find.byKey(const ValueKey<String>('band-sel:players:RealOne')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('band-sel:players:RealTwo')), findsOneWidget);

      // Shrinking heightFactor monotonically moves RealOne smoothly upward with zero jump to final settled position.
      await pumpFrame(0.5, 0.125);
      final topAtHalf = tester.getTopLeft(find.text('RealOne')).dy;
      expect(topAtHalf, lessThan(topAtFull));

      await pumpFrame(0.1, 0.001);
      final topNearZero = tester.getTopLeft(find.text('RealOne')).dy;
      expect(topNearZero, lessThan(topAtHalf));

      // Final settled frame (exiting rows removed, rowExits == null) aligns cleanly with topNearZero -> 0 snap!
      await tester.pumpWidget(
        wrapTable(
          BandTable(
            key: const ValueKey<String>('t:players'),
            id: 'players',
            ui: ui,
            columns: cols,
            rows: rows.sublist(2),
            rowKeys: keys.sublist(2),
          ),
        ),
      );
      await tester.pump();
      final topSettled = tester.getTopLeft(find.text('RealOne')).dy;
      expect(topSettled, lessThanOrEqualTo(topNearZero));
      expect((topNearZero - topSettled).abs(), lessThanOrEqualTo(5.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('scrolled table keeps exact mid-list anchor on removal and allows scrolling past exiting rows during hold', (tester) async {
      final ui = UiSettings.memory();
      addTearDown(ui.dispose);
      const cols = <BandColumn>[
        BandColumn('Name', 160, fitMax: 240),
        BandColumn('Score', 60, right: true, sorted: true),
      ];

      // 1. 8 exiting + 4 live rows in a 6-row viewport: live rows below fold stay reachable by scrolling during hold!
      final holdRows = <List<(String, bool, bool)>>[
        for (var i = 0; i < 8; i++) <(String, bool, bool)>[('HoldGhost_$i', true, false), ('${30 - i}', true, false)],
        for (var i = 0; i < 4; i++) <(String, bool, bool)>[('HoldReal_$i', false, false), ('${10 - i}', false, false)],
      ];
      final holdKeys = <String>[
        for (var i = 0; i < 8; i++) 'HoldGhost_$i',
        for (var i = 0; i < 4; i++) 'HoldReal_$i',
      ];
      await tester.pumpWidget(
        wrapTable(
          BandTable(
            key: const ValueKey<String>('t:holdscroll'),
            id: 'holdscroll',
            ui: ui,
            columns: cols,
            rows: holdRows,
            rowKeys: holdKeys,
            rowExits: <BandRowExit?>[
              for (var i = 0; i < 8; i++) (opacity: 1.0, heightFactor: 1.0),
              for (var i = 0; i < 4; i++) null,
            ],
          ),
          height: 120,
        ),
      );
      await tester.pump();
      expect(find.text('HoldReal_3'), findsNothing);
      final holdCenter = tester.getCenter(find.byKey(const ValueKey<String>('t:holdscroll')));
      final holdPtr = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(holdPtr.hover(holdCenter));
      // Wheel down twice (6 rows): reaches HoldReal_3 cleanly without skipping all exiting rows on tick 1.
      await tester.sendEventToBinding(holdPtr.scroll(const Offset(0, 120)));
      await tester.pump();
      expect(find.text('HoldGhost_3'), findsOneWidget);
      await tester.sendEventToBinding(holdPtr.scroll(const Offset(0, 120)));
      await tester.pump();
      expect(find.text('HoldReal_3'), findsOneWidget);

      // 2. Mid-list scroll anchoring with 25 exiting rows above and 15 live rows: exact dy stays 0-jump after removal!
      final allRows = <List<(String, bool, bool)>>[
        for (var i = 0; i < 25; i++) <(String, bool, bool)>[('Ghost_$i', true, false), ('${50 - i}', true, false)],
        for (var i = 0; i < 15; i++) <(String, bool, bool)>[('Real_$i', false, false), ('${20 - i}', false, false)],
      ];
      final allKeys = <String>[
        for (var i = 0; i < 25; i++) 'Ghost_$i',
        for (var i = 0; i < 15; i++) 'Real_$i',
      ];
      await tester.pumpWidget(
        wrapTable(
          BandTable(
            key: const ValueKey<String>('t:scroll'),
            id: 'scroll',
            ui: ui,
            columns: cols,
            rows: allRows,
            rowKeys: allKeys,
            rowExits: <BandRowExit?>[
              for (var i = 0; i < 25; i++) (opacity: 1.0, heightFactor: 1.0),
              for (var i = 0; i < 15; i++) null,
            ],
          ),
          height: 120,
        ),
      );
      await tester.pump();

      // Scroll down 9 wheel ticks (27 rows -> Real_2 at top of viewport, NOT clamped at bottom!).
      final center = tester.getCenter(find.byKey(const ValueKey<String>('t:scroll')));
      final pointer = TestPointer(2, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      for (var s = 0; s < 9; s++) {
        await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
        await tester.pump();
      }
      expect(find.text('Real_2'), findsOneWidget);
      expect(find.text('Real_14'), findsNothing);
      final real2DyBefore = tester.getTopLeft(find.text('Real_2')).dy;

      // Collapse all 25 rows above viewport smoothly without RenderFlex overflow or dy drift.
      for (final hf in const <double>[0.75, 0.5, 0.25, 0.05]) {
        await tester.pumpWidget(
          wrapTable(
            BandTable(
              key: const ValueKey<String>('t:scroll'),
              id: 'scroll',
              ui: ui,
              columns: cols,
              rows: allRows,
              rowKeys: allKeys,
              rowExits: <BandRowExit?>[
                for (var i = 0; i < 25; i++) (opacity: hf * hf, heightFactor: hf),
                for (var i = 0; i < 15; i++) null,
              ],
            ),
            height: 120,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(tester.getTopLeft(find.text('Real_2')).dy, closeTo(real2DyBefore, 1.0));
      }

      // Remove the 25 exiting rows: mid-list Real_2 stays at the EXACT same dy (0 px jump)!
      await tester.pumpWidget(
        wrapTable(
          BandTable(
            key: const ValueKey<String>('t:scroll'),
            id: 'scroll',
            ui: ui,
            columns: cols,
            rows: allRows.sublist(25),
            rowKeys: allKeys.sublist(25),
          ),
          height: 120,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Real_2'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Real_2')).dy, equals(real2DyBefore));
    });

    testWidgets('freezes user-sorted order, auto-fit column widths, and scrollbar reserve with zero horizontal shift during fade-out', (tester) async {
      final ui = UiSettings.memory();
      addTearDown(ui.dispose);
      const cols = <BandColumn>[
        BandColumn('Name', 120, fitMax: 240),
        BandColumn('Score', 60, right: true, sorted: true),
      ];
      final initialRows = <List<(String, bool, bool)>>[
        const <(String, bool, bool)>[('WideExitingGhostPlayerName', false, false), ('10', false, false)],
        for (var i = 0; i < 8; i++) <(String, bool, bool)>[('Ghost_$i', false, false), ('${20 + i}', false, false)],
        const <(String, bool, bool)>[('Alpha', false, false), ('5', false, false)],
        const <(String, bool, bool)>[('Zeta', false, false), ('15', false, false)],
      ];
      final initialKeys = <String>[
        'WideExitingGhostPlayerName',
        for (var i = 0; i < 8; i++) 'Ghost_$i',
        'Alpha',
        'Zeta',
      ];
      await tester.pumpWidget(
        wrapTable(
          BandTable(
            key: const ValueKey<String>('t:freeze'),
            id: 'freeze',
            ui: ui,
            columns: cols,
            rows: initialRows,
            rowKeys: initialKeys,
          ),
          width: 300,
          height: 120, // 11 rows overflow vertically -> scrollbar lane active
        ),
      );
      await tester.pump();

      // Sort by Name column so Alpha is near top and WideExitingGhostPlayerName is below.
      final tableState = tester.state<BandTableState>(find.byKey(const ValueKey<String>('t:freeze')));
      tableState.sortBy(0);
      await tester.pump();

      final scoreHeaderXBefore = tester.getTopLeft(find.text('Score')).dx;
      final alphaDyBefore = tester.getTopLeft(find.text('Alpha')).dy;

      // Start exit batch with (fake) suffix on the widest exiting name AND cross scrollbar threshold during collapse!
      for (final hf in const <double>[1.0, 0.5, 0.1]) {
        await tester.pumpWidget(
          wrapTable(
            BandTable(
              key: const ValueKey<String>('t:freeze'),
              id: 'freeze',
              ui: ui,
              columns: cols,
              rows: <List<(String, bool, bool)>>[
                const <(String, bool, bool)>[('WideExitingGhostPlayerName', true, false), ('10', true, false)],
                for (var i = 0; i < 8; i++) <(String, bool, bool)>[('Ghost_$i', true, false), ('${20 + i}', true, false)],
                const <(String, bool, bool)>[('Alpha', false, false), ('999', false, false)],
                const <(String, bool, bool)>[('Zeta', false, false), ('1', false, false)],
              ],
              rowKeys: initialKeys,
              rowSuffixes: <String?>[
                fakePlayerSuffix,
                for (var i = 0; i < 8; i++) fakePlayerSuffix,
                null,
                null,
              ],
              rowExits: <BandRowExit?>[
                (opacity: hf * hf, heightFactor: hf),
                for (var i = 0; i < 8; i++) (opacity: hf * hf, heightFactor: hf),
                null,
                null,
              ],
            ),
            width: 300,
            height: 120,
          ),
        );
        await tester.pump();
        expect(
          tester.getTopLeft(find.text('Score')).dx,
          equals(scoreHeaderXBefore),
          reason: 'Score column must have 0.0px horizontal shift at hf=$hf despite (fake) suffix and scrollbar threshold crossing',
        );
        if (hf == 1.0) {
          expect(tester.getTopLeft(find.text('Alpha')).dy, equals(alphaDyBefore));
        }
      }
    });
  });

  group('PxList (2003 Original) smooth collapse and hit-testing', () {
    testWidgets('ignores exiting clicks, aligns hit-testing with rounded painted bounds, and preserves selection across removal', (tester) async {
      final clicked = <int>[];
      Widget buildList(List<PxRow> rows) => Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              height: 150, // (150 - 20) % 17 == 11 != 0 (non-multiple viewport height)
              child: PxList(
                key: const ValueKey<String>('px:test'),
                headers: const <String>['#', 'Player', 'Score', 'Ping'],
                colX: const <double>[0, 24, -100, -50],
                selectable: true,
                rows: rows,
                onRowMenu: (i, _) => clicked.add(i),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        buildList(const <PxRow>[
          PxRow(<String>['1', 'Ghost1', '20', '10'], dimAll: true, opacity: 0.2, heightFactor: 0.5, exiting: true, stableKey: 'Ghost1'),
          PxRow(<String>['2', 'RealPlayer', '10', '25'], dimFirst: true, stableKey: 'RealPlayer'),
          PxRow(<String>['3', 'OtherPlayer', '5', '30'], dimFirst: true, stableKey: 'OtherPlayer'),
        ]),
      );
      await tester.pump();

      final listTopLeft = tester.getTopLeft(find.byType(PxList));
      // Right-click inside the collapsing Ghost1 row (height 17*0.5 = 8.5 -> rounds to 9px: y = 19..28).
      // Tap at y = 27.6 (8.6px below header): must STILL be ignored (matches rounded 9px paint boundary)!
      final g1 = await tester.startGesture(listTopLeft + const Offset(40, 27.6), buttons: kSecondaryMouseButton);
      await g1.up();
      await tester.pump();
      expect(clicked, isEmpty);

      // Left-click + right-click inside RealPlayer (starts at y = 19 + 9 = 28, tap at y = 34): hits row index 1!
      await tester.tapAt(listTopLeft + const Offset(40, 34));
      await tester.pump();
      final g2 = await tester.startGesture(listTopLeft + const Offset(40, 34), buttons: kSecondaryMouseButton);
      await g2.up();
      await tester.pump();
      expect(clicked, <int>[1]);

      // Remove exiting Ghost1: RealPlayer moves to index 0 cleanly without errors or transferring selection to OtherPlayer.
      await tester.pumpWidget(
        buildList(const <PxRow>[
          PxRow(<String>['1', 'RealPlayer', '10', '25'], dimFirst: true, stableKey: 'RealPlayer'),
          PxRow(<String>['2', 'OtherPlayer', '5', '30'], dimFirst: true, stableKey: 'OtherPlayer'),
        ]),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('stableKey distinguishes duplicate names from literal name#2 players', (tester) async {
      const raw = <PlayerInfo>[
        PlayerInfo('Alex', 10, '5:00'),
        PlayerInfo('Alex', 8, '4:00'),
        PlayerInfo('Alex#2', 6, '3:00'),
      ];
      final all = playerCells('goldsrc', raw);
      expect(all.map((c) => c.stableKey).toSet(), hasLength(3));

      final tracker = FakePlayerFadeTracker(vsync: tester, onTick: () {});
      addTearDown(tracker.dispose);

      tracker.sync(
        serverKey: 'srv-dup',
        animate: true,
        visibleCells: all,
        hiddenCells: const <PlayerCells>[],
      );

      // Hide literal Alex#2 while both Alex rows remain visible: Alex#2 must exit cleanly without colliding with Alex occ #2.
      final visible = playerCells('goldsrc', raw.sublist(0, 2));
      final hidden = FakePlayerFadeTracker.hiddenCellsOf('goldsrc', raw, const <int>{2});
      expect(hidden, hasLength(1));
      expect(hidden.single.name, 'Alex#2');

      final rows = tracker.sync(
        serverKey: 'srv-dup',
        animate: true,
        visibleCells: visible,
        hiddenCells: hidden,
      );
      expect(tracker.isAnimating, isTrue);
      final exiting = rows.where((r) => r.exiting).toList();
      expect(exiting, hasLength(1));
      expect(exiting.single.cell.name, 'Alex#2');
      expect(rows.where((r) => !r.exiting).map((r) => r.cell.name).toList(), <String>['Alex', 'Alex']);
      tracker.clear();
    });
  });

  group('InlineSpinner lifecycle and bottom summary footer wording', () {
    testWidgets('InlineSpinner animates under Windows SPI_GETCLIENTAREAANIMATION=0 and MinAnimate=0, hides cleanly on Flutter reduceMotion, and disposes with zero tickers', (tester) async {
      // 1. Windows SPI_GETCLIENTAREAANIMATION=0 (UiSettings.reduceMotion=true) + MinAnimate=0 (disableAnimations=true): spinner rotates smoothly!
      UiSettings.reduceMotion = true;
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true, reduceMotion: false),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: InlineSpinner(size: 10, color: Color(0xFF999999)),
            ),
          ),
        ),
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0), reason: 'spinner must rotate under Windows SPI_GETCLIENTAREAANIMATION=0 and MinAnimate=0');
      expect(find.descendant(of: find.byType(InlineSpinner), matching: find.byType(CustomPaint)), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(InlineSpinner), findsOneWidget);

      // 2. Explicit Flutter reduceMotion=true hides spinner cleanly (zero CustomPaint, zero active tickers).
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(reduceMotion: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: InlineSpinner(size: 10, color: Color(0xFF999999)),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0, reason: 'reduceMotion must stop spinner with zero active tickers');
      expect(find.descendant(of: find.byType(InlineSpinner), matching: find.byType(CustomPaint)), findsNothing, reason: 'reduceMotion must hide spinner instead of painting a frozen arc');

      // 3. Re-enable and unmount: zero lingering tickers on dispose.
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: false, reduceMotion: false),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: InlineSpinner(size: 10, color: Color(0xFF999999)),
            ),
          ),
        ),
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
      expect(tester.binding.transientCallbackCount, 0, reason: 'unmounted InlineSpinner must leave zero active tickers');
    });

    test('fakePlayerHeaderStatus and fakePlayerFooterSummary cover steady, variable-tail Design A, rotating fake maps, and provisional empty gate', () {
      const samplePlayer = <PlayerInfo>[PlayerInfo('RealOne', 10, '5:00')];

      // Active checking / filtering states spin in header and suppress bottom footer.
      final checking = fakePlayerHeaderStatus(
        filtered: const FilteredPlayers(samplePlayer, checking: true, phase: VerificationPhase.checking),
        hideFakePlayers: true,
      );
      expect((checking.kind, checking.label, checking.spinning), (FakePlayerStatusKind.checking, 'Checking players...', true));
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, hidden: 5, mapSpoofing: true),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
          spinning: true,
        ).label,
        isEmpty,
      );

      final filtering = fakePlayerHeaderStatus(
        filtered: const FilteredPlayers(samplePlayer, hidden: 5, filtering: true, phase: VerificationPhase.stable),
        hideFakePlayers: true,
        fading: true,
      );
      expect(
        (filtering.kind, filtering.label, filtering.spinning),
        (FakePlayerStatusKind.filtering, 'Fake players detected, filtering...', true),
      );

      // Steady exact-count cases (no map spoof / fake maps detected / rotating fake maps).
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, hidden: 1, filtering: true, phase: VerificationPhase.stable),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
        ).label,
        '1 fake player hidden (spoofed by server)',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, hidden: 12, filtering: true, phase: VerificationPhase.stable),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
        ).label,
        '12 fake players hidden (spoofed by server)',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(<PlayerInfo>[], hidden: 1, filtering: true, phase: VerificationPhase.stable),
          hideFakePlayers: true,
          hasVisiblePlayers: false,
        ).label,
        'Server is actually empty - 1 fake player hidden',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(<PlayerInfo>[], hidden: 12, filtering: true, phase: VerificationPhase.stable),
          hideFakePlayers: true,
          hasVisiblePlayers: false,
        ).label,
        'Server is actually empty - 12 fake players hidden',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, hidden: 12, filtering: true, phase: VerificationPhase.stable, mapSpoofing: true),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
        ).label,
        '12 fake players hidden, fake maps detected (spoofed by server)',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, hidden: 12, filtering: true, phase: VerificationPhase.stable, mapSpoofing: true, rotatingMaps: true),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
        ).label,
        '12 fake players hidden, rotating fake maps (spoofed by server)',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(<PlayerInfo>[], hidden: 12, filtering: true, phase: VerificationPhase.stable, mapSpoofing: true, rotatingMaps: true),
          hideFakePlayers: true,
          hasVisiblePlayers: false,
        ).label,
        'Server is actually empty - 12 fake players hidden, rotating fake maps',
      );

      // Variable-tail Design A: calm count-free footer + live count and recent range in tooltip!
      final varRem = fakePlayerFooterSummary(
        filtered: const FilteredPlayers(
          samplePlayer,
          hidden: 19,
          filtering: true,
          phase: VerificationPhase.stable,
          variableFakeCount: true,
          hiddenMin: 11,
          hiddenMax: 26,
        ),
        hideFakePlayers: true,
        hasVisiblePlayers: true,
      );
      expect(varRem.label, 'Fake players hidden (spoofed by server)');
      expect(varRem.tooltip, '19 fake players hidden now (recent range: 11-26)');

      final varRot = fakePlayerFooterSummary(
        filtered: const FilteredPlayers(
          samplePlayer,
          hidden: 16,
          filtering: true,
          phase: VerificationPhase.stable,
          mapSpoofing: true,
          rotatingMaps: true,
          variableFakeCount: true,
          hiddenMin: 11,
          hiddenMax: 26,
        ),
        hideFakePlayers: true,
        hasVisiblePlayers: true,
      );
      expect(varRot.label, 'Fake players hidden, rotating fake maps (spoofed by server)');
      expect(varRot.tooltip, '16 fake players hidden now (recent range: 11-26)');

      final varEmpty = fakePlayerFooterSummary(
        filtered: const FilteredPlayers(
          <PlayerInfo>[],
          hidden: 22,
          filtering: true,
          phase: VerificationPhase.stable,
          variableFakeCount: true,
          hiddenMin: 14,
          hiddenMax: 25,
        ),
        hideFakePlayers: true,
        hasVisiblePlayers: false,
      );
      expect(varEmpty.label, 'Server is actually empty - fake players hidden');
      expect(varEmpty.tooltip, '22 fake players hidden now (recent range: 14-25)');

      // Empty gate: provisionalHidden > 0 MUST NOT claim "Server is actually empty"!
      final provisionalNotEmpty = fakePlayerFooterSummary(
        filtered: const FilteredPlayers(
          <PlayerInfo>[],
          hidden: 18,
          provisionalHidden: 2,
          filtering: true,
          phase: VerificationPhase.stable,
          variableFakeCount: true,
          hiddenMin: 14,
          hiddenMax: 20,
        ),
        hideFakePlayers: true,
        hasVisiblePlayers: false,
      );
      expect(provisionalNotEmpty.label, 'Fake players hidden (spoofed by server)');
      expect(provisionalNotEmpty.label.toLowerCase(), isNot(contains('empty')));

      // Standalone mapSpoofing vs rotatingMaps.
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, mapSpoofing: true),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
        ).label,
        'Fake maps detected (spoofed by server)',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, mapSpoofing: true, rotatingMaps: true),
          hideFakePlayers: true,
          hasVisiblePlayers: true,
        ).label,
        'Rotating fake maps detected (spoofed by server)',
      );
      expect(
        fakePlayerFooterSummary(
          filtered: const FilteredPlayers(samplePlayer, detected: 8, mapSpoofing: true, rotatingMaps: true),
          hideFakePlayers: false,
          hasVisiblePlayers: true,
        ).label,
        'Rotating fake maps detected (spoofed by server)',
      );
    });
  });
}
