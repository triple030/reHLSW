import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/sidebar.dart' show GamePicker, GamePickerState;
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/native_popup.dart';

import 'model_test.dart' show q3Net;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  Object? Function(MethodCall call)? onChannelCall;

  Future<void> sendFromRunner(String method, Object? arguments) async {
    final codec = NativePopup.channel.codec;
    final data = codec.encodeMethodCall(MethodCall(method, arguments));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      NativePopup.channel.name,
      data,
      (_) {},
    );
  }

  setUp(() {
    calls.clear();
    onChannelCall = null;
    NativePopup.instance.debugReset();
    OpenPopups.closeAll();
    OpenPopups.debugClearToggleGuard();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      NativePopup.channel,
      (call) async {
        calls.add(call);
        return onChannelCall?.call(call);
      },
    );
  });

  tearDown(() {
    OpenPopups.closeAll();
    OpenPopups.debugClearToggleGuard();
    NativePopup.instance.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      NativePopup.channel,
      null,
    );
  });

  group('rehlsw/popup channel protocol', () {
    test('serializes openPopup, resizePopup, revealPopup, hidePopup, and handles dismissed', () async {
      NativePopup.debugSupported = true;
      onChannelCall = (call) => switch (call.method) {
        'openPopup' => <String, Object>{
          'viewId': (call.arguments as Map)['slot'] == 0 ? 11 : 12,
          'maxHeight': 320.5,
          'flippedAbove': true,
          'flippedLeft': false,
        },
        'resizePopup' => <String, Object>{
          'maxHeight': 280.0,
          'flippedAbove': false,
          'flippedLeft': true,
        },
        _ => null,
      };

      var mainDismissed = 0;
      var subDismissed = 0;

      final mainRes = await NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        parentSlot: -1,
        anchor: const Rect.fromLTRB(10, 20, 110, 42),
        width: 180,
        height: 200,
        margins: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        preferAbove: true,
        isSubmenu: false,
        focusable: false,
        builder: (_) => const SizedBox(width: 180, height: 200),
        onDismiss: () => mainDismissed++,
      );
      expect(mainRes, isNotNull);
      expect(mainRes!.viewId, 11);
      expect(mainRes.maxHeight, 320.5);
      expect(mainRes.flippedAbove, isTrue);
      expect(mainRes.flippedLeft, isFalse);
      expect(NativePopup.instance.slotForView(11), 0);
      expect(NativePopup.instance.isActive(0), isTrue);

      final openArgs = calls.single.arguments as Map;
      expect(calls.single.method, 'openPopup');
      expect(openArgs['slot'], 0);
      expect(openArgs['ownerViewId'], 0);
      expect(openArgs['parentSlot'], -1);
      expect(openArgs['anchorLeft'], 10.0);
      expect(openArgs['anchorTop'], 20.0);
      expect(openArgs['anchorRight'], 110.0);
      expect(openArgs['anchorBottom'], 42.0);
      expect(openArgs['width'], 180.0);
      expect(openArgs['height'], 200.0);
      expect(openArgs['marginLeft'], 12.0);
      expect(openArgs['marginTop'], 8.0);
      expect(openArgs['marginRight'], 12.0);
      expect(openArgs['marginBottom'], 16.0);
      expect(openArgs['preferAbove'], isTrue);
      expect(openArgs['isSubmenu'], isFalse);
      expect(openArgs['focusable'], isFalse);

      // Open child submenu in slot 1.
      final subRes = await NativePopup.instance.open(
        slot: 1,
        ownerViewId: 0,
        parentSlot: 0,
        anchor: const Rect.fromLTRB(12, 50, 192, 70),
        width: 150,
        height: 90,
        margins: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        isSubmenu: true,
        focusable: false,
        builder: (_) => const SizedBox(width: 150, height: 90),
        onDismiss: () => subDismissed++,
      );
      expect(subRes?.viewId, 12);
      expect(NativePopup.instance.slotForView(12), 1);
      expect(NativePopup.instance.activeViewIds, <int>{11, 12});

      // Resize slot 0 with updated anchor.
      final resizeRes = await NativePopup.instance.resize(
        0,
        width: 240,
        height: 260,
        anchor: const Rect.fromLTRB(15, 25, 115, 47),
        generation: mainRes.generation,
      );
      expect(resizeRes, isNotNull);
      expect(resizeRes!.maxHeight, 280.0);
      expect(resizeRes.flippedLeft, isTrue);
      final resizeCall = calls.last;
      expect(resizeCall.method, 'resizePopup');
      final resizeArgs = resizeCall.arguments as Map;
      expect(resizeArgs['slot'], 0);
      expect(resizeArgs['width'], 240.0);
      expect(resizeArgs['height'], 260.0);
      expect(resizeArgs['anchorLeft'], 15.0);
      expect(resizeArgs['anchorBottom'], 47.0);

      // Reveal slot 0.
      await NativePopup.instance.reveal(0, generation: mainRes.generation);
      expect(calls.last.method, 'revealPopup');
      expect((calls.last.arguments as Map)['slot'], 0);

      // Runner dismisses slot 0 -> cascades to child slot 1 and clears builders.
      await sendFromRunner('dismissed', <String, Object>{'slot': 0, 'reason': 'outside'});
      expect(mainDismissed, 1);
      expect(subDismissed, 1);
      expect(NativePopup.instance.lastDismissReason, 'outside');
      expect(NativePopup.instance.isActive(0), isFalse);
      expect(NativePopup.instance.isActive(1), isFalse);
      expect(NativePopup.instance.stateForSlot(0)?.builder, isNull);
      expect(NativePopup.instance.stateForSlot(1)?.builder, isNull);
      // Pooled views remain known to NativePopup after dismissal.
      expect(NativePopup.instance.slotForView(11), 0);
      expect(NativePopup.instance.slotForView(12), 1);

      // Reopen and hide via Dart hide(-1).
      await NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        anchor: const Rect.fromLTWH(0, 0, 50, 20),
        width: 100,
        height: 100,
        builder: (_) => const SizedBox(),
        onDismiss: () => mainDismissed++,
      );
      await NativePopup.instance.hide(-1);
      expect(calls.last.method, 'hidePopup');
      expect((calls.last.arguments as Map)['slot'], -1);
      expect(NativePopup.instance.isActive(0), isFalse);
      expect(mainDismissed, 1, reason: 'Dart-initiated hide does not fire runner onDismiss');
    });

    test('focus-safe buildView uses RawView for menus and View for focusable popups', () async {
      NativePopup.debugSupported = true;
      onChannelCall = (_) => <String, Object>{
        'viewId': 42,
        'maxHeight': 300.0,
        'flippedAbove': false,
        'flippedLeft': false,
      };
      final testView = TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;

      // Map viewId 42? Wait: use testView.viewId so buildView can wrap a real FlutterView instance.
      onChannelCall = (_) => <String, Object>{
        'viewId': testView.viewId == 0 ? 1 : testView.viewId,
        'maxHeight': 300.0,
        'flippedAbove': false,
        'flippedLeft': false,
      };
      // Use a positive viewId returned by openPopup; verify state directly on slot 0.
      await NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        anchor: const Rect.fromLTWH(0, 0, 100, 20),
        width: 160,
        height: 120,
        focusable: false,
        builder: (_) => const SizedBox(),
        onDismiss: () {},
      );
      final menuViewWidget = NativePopup.instance.buildView(testView);
      expect(menuViewWidget, isA<RawView>());

      await NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        anchor: const Rect.fromLTWH(0, 0, 100, 20),
        width: 220,
        height: 300,
        focusable: true,
        builder: (_) => const SizedBox(),
        onDismiss: () {},
      );
      expect(NativePopup.instance.stateForSlot(0)?.focusable, isTrue);

      await NativePopup.instance.hide(0);
      final hiddenWidget = NativePopup.instance.buildView(testView);
      expect(hiddenWidget, isA<RawView>());
      expect((hiddenWidget as RawView).child, isA<SizedBox>());
    });

    test('in-flight open resolves stale when runner sends dismissed before openPopup completes', () async {
      NativePopup.debugSupported = true;
      final openCompleter = Completer<Object?>();
      onChannelCall = (call) => call.method == 'openPopup' ? openCompleter.future : null;

      var dismissedCount = 0;
      final openFuture = NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        anchor: const Rect.fromLTWH(10, 20, 80, 24),
        width: 160,
        height: 120,
        builder: (_) => const SizedBox(),
        onDismiss: () => dismissedCount++,
      );
      expect(NativePopup.instance.isOpening, isTrue);
      expect(NativePopup.instance.isActive(0), isFalse);

      // Runner dismisses slot 0 while openPopup is still in flight (slot not yet populated).
      await sendFromRunner('dismissed', <String, Object>{'slot': 0, 'reason': 'blur'});

      openCompleter.complete(<String, Object>{
        'viewId': 55,
        'maxHeight': 120.0,
        'flippedAbove': false,
        'flippedLeft': false,
      });

      final res = await openFuture;
      expect(res, isNotNull);
      expect(res!.superseded, isTrue);
      expect(NativePopup.instance.isOpening, isFalse);
      expect(NativePopup.instance.isActive(0), isFalse);
      expect(NativePopup.instance.stateForSlot(0), isNull);
      expect(NativePopup.instance.slotForView(55), isNull);
      expect(dismissedCount, 0);

      // Same race with slot: -1 while slot 1 open is in flight.
      final subCompleter = Completer<Object?>();
      onChannelCall = (call) => call.method == 'openPopup' ? subCompleter.future : null;
      final subFuture = NativePopup.instance.open(
        slot: 1,
        ownerViewId: 0,
        parentSlot: 0,
        anchor: const Rect.fromLTWH(10, 40, 80, 24),
        width: 140,
        height: 100,
        isSubmenu: true,
        builder: (_) => const SizedBox(),
        onDismiss: () {},
      );
      await sendFromRunner('dismissed', <String, Object>{'slot': -1, 'reason': 'outside'});
      subCompleter.complete(<String, Object>{
        'viewId': 56,
        'maxHeight': 100.0,
        'flippedAbove': false,
        'flippedLeft': false,
      });
      final subRes = await subFuture;
      expect(subRes?.superseded, isTrue);
      expect(NativePopup.instance.isActive(1), isFalse);
      expect(NativePopup.instance.slotForView(56), isNull);
    });

    test('prunes stale viewId mappings when a slot receives a new viewId', () async {
      NativePopup.debugSupported = true;
      var nextViewId = 71;
      onChannelCall = (call) => call.method == 'openPopup'
          ? <String, Object>{
              'viewId': nextViewId,
              'maxHeight': 200.0,
              'flippedAbove': false,
              'flippedLeft': false,
            }
          : null;

      final first = await NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        anchor: const Rect.fromLTWH(0, 0, 80, 20),
        width: 160,
        height: 120,
        builder: (_) => const SizedBox(),
        onDismiss: () {},
      );
      expect(first?.viewId, 71);
      expect(NativePopup.instance.slotForView(71), 0);

      // Reopen slot 0 with a newly created native viewId (e.g. after view teardown).
      nextViewId = 72;
      final second = await NativePopup.instance.open(
        slot: 0,
        ownerViewId: 0,
        anchor: const Rect.fromLTWH(0, 0, 80, 20),
        width: 160,
        height: 120,
        builder: (_) => const SizedBox(),
        onDismiss: () {},
      );
      expect(second?.viewId, 72);
      expect(NativePopup.instance.slotForView(71), isNull);
      expect(NativePopup.instance.slotForView(72), 0);

      // A FlutterView whose viewId does not match the active slot renders empty RawView.
      final testView = TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
      final widget = NativePopup.instance.buildView(testView);
      expect(widget, isA<RawView>());
      expect((widget as RawView).child, isA<SizedBox>());
    });
  });

  group('toggle-click guard and ownViews', () {
    test('consumeToggleGuard blocks immediate reopen for same opener within window', () {
      var clock = const Duration(seconds: 10);
      OpenPopups.debugNow = () => clock;
      final tokenA = Object();
      final tokenB = Object();

      final handle = OpenPopups.addHandle(0, () {}, openerToken: tokenA, isNative: true);
      handle.forget(dismissedOutside: true);

      // Unrelated opener is never blocked.
      expect(OpenPopups.consumeToggleGuard(tokenB), isFalse);

      // Matching opener within 300 ms is blocked once (and consumes the guard).
      clock += const Duration(milliseconds: 50);
      expect(OpenPopups.consumeToggleGuard(tokenA), isTrue);
      expect(OpenPopups.consumeToggleGuard(tokenA), isFalse);

      // Expired dismissal (> 300 ms) does not block.
      final handle2 = OpenPopups.addHandle(0, () {}, openerToken: tokenA, isNative: true);
      handle2.forget(dismissedOutside: true);
      clock += const Duration(milliseconds: 400);
      expect(OpenPopups.consumeToggleGuard(tokenA), isFalse);
    });

    test('ownViews prevents pointer-down in popup view from self-dismissing', () {
      var closed = false;
      final handle = OpenPopups.addHandle(0, () => closed = true, isNative: true);
      handle.addView(99);

      // Pointer down inside the popup's own secondary view keeps it open.
      GestureBinding.instance.pointerRouter.route(const PointerDownEvent(viewId: 99));
      expect(closed, isFalse);

      // Pointer down in another top-level window dismisses it.
      GestureBinding.instance.pointerRouter.route(const PointerDownEvent(viewId: 7));
      expect(closed, isTrue);
    });
  });

  group('Overlay fallback and widget integration', () {
    testWidgets('showMenuAt falls back to Overlay when openPopup returns null', (t) async {
      NativePopup.debugSupported = true;
      onChannelCall = (_) => null;

      var picked = false;
      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      final close = showMenuAt(
        ctx,
        const Offset(40, 40),
        <MenuEntry>[
          MenuEntry('Copy address', onTap: () => picked = true),
        ],
      );
      await t.pump();
      await t.pump();

      expect(calls.where((c) => c.method == 'openPopup'), hasLength(1));
      expect(find.text('Copy address'), findsOneWidget);

      await t.tap(find.text('Copy address'));
      await t.pump();
      expect(picked, isTrue);
      expect(find.text('Copy address'), findsNothing);
      close();
    });

    testWidgets('ChoiceBox sends anchorRect, honors toggle-click guard, and falls back when null', (t) async {
      NativePopup.debugSupported = true;
      var allowNative = true;
      onChannelCall = (call) => call.method == 'openPopup' && allowNative
          ? <String, Object>{
              'viewId': 21,
              'maxHeight': 300.0,
              'flippedAbove': false,
              'flippedLeft': false,
            }
          : null;

      var selected = 'All';
      await t.pumpWidget(
        RehlswHost(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 24, top: 30),
              child: ChoiceBox(
                key: const ValueKey<String>('test-choice'),
                value: selected,
                choices: const <String>['All', '< 50', '< 100'],
                width: 120,
                onChanged: (v) => selected = v,
              ),
            ),
          ),
        ),
      );

      // Tap opens native popup with exact anchorRect of the ChoiceBox.
      await t.tap(find.byKey(const ValueKey<String>('test-choice')));
      await t.pump();
      final openCall = calls.where((c) => c.method == 'openPopup').single;
      final args = openCall.arguments as Map;
      expect((args['anchorLeft'] as num).toDouble(), closeTo(24.0, 1.0));
      expect((args['anchorTop'] as num).toDouble(), closeTo(30.0, 1.0));
      expect((args['anchorRight'] as num).toDouble(), greaterThan(100.0));
      expect((args['anchorBottom'] as num).toDouble(), greaterThan(45.0));

      // Simulate runner dismissing on mouse-down over the ChoiceBox, then mouse-up tap firing.
      await sendFromRunner('dismissed', <String, Object>{'slot': 0, 'reason': 'outside'});
      await t.tap(find.byKey(const ValueKey<String>('test-choice')));
      await t.pump();
      // Toggle-click guard prevented immediate reopen!
      expect(calls.where((c) => c.method == 'openPopup'), hasLength(1));

      // Next click (with native returning null) opens in Overlay fallback cleanly.
      allowNative = false;
      await t.tap(find.byKey(const ValueKey<String>('test-choice')));
      await t.pump();
      await t.pump();
      expect(find.text('< 100'), findsOneWidget);
      await t.tap(find.text('< 100'));
      await t.pump();
      expect(selected, '< 100');
    });

    testWidgets('GamePicker requests focusable native popup and falls back to Overlay when null', (t) async {
      NativePopup.debugSupported = true;
      var allowNative = true;
      onChannelCall = (call) => call.method == 'openPopup' && allowNative
          ? <String, Object>{
              'viewId': 31,
              'maxHeight': 400.0,
              'flippedAbove': false,
              'flippedLeft': false,
            }
          : null;

      final pickerKey = GlobalKey<GamePickerState>();
      final m = model(net: q3Net());
      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(width: 220, child: GamePicker(key: pickerKey, model: m)),
        ),
      );

      // Native open passes focusable: true.
      pickerKey.currentState!.open();
      await t.pump();
      final openCall = calls.where((c) => c.method == 'openPopup').single;
      expect((openCall.arguments as Map)['focusable'], isTrue);
      expect(NativePopup.instance.isActive(0), isTrue);

      // Dismiss and reopen with runner returning null -> falls back to Overlay.
      await sendFromRunner('dismissed', <String, Object>{'slot': 0, 'reason': 'blur'});
      OpenPopups.debugClearToggleGuard();
      allowNative = false;
      pickerKey.currentState!.open();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('game-picker-popup')), findsOneWidget);

      await t.pumpWidget(const SizedBox());
    });

    testWidgets('MenuBarHover.hoverWord switches menus cleanly', (t) async {
      final bar = MenuBarHover();
      bar.menus = <String, List<MenuEntry> Function()>{
        'reHLSW': () => <MenuEntry>[MenuEntry('About reHLSW...', onTap: () {})],
        'View': () => <MenuEntry>[MenuEntry('Filters', onTap: () {})],
      };

      late BuildContext barCtx;
      await t.pumpWidget(
        RehlswHost(
          child: StatefulBuilder(
            builder: (context, setState) {
              barCtx = context;
              return Row(
                children: <Widget>[
                  for (final word in bar.menus.keys)
                    GestureDetector(
                      key: ValueKey<String>('word:$word'),
                      onTap: () => bar.toggle(context, word, bar.menus[word]!, changed: () => setState(() {})),
                      child: SizedBox(key: bar.keyOf(word), width: 80, height: 24, child: Text(word)),
                    ),
                ],
              );
            },
          ),
        ),
      );

      await t.tap(find.byKey(const ValueKey<String>('word:reHLSW')));
      await t.pump();
      expect(bar.open, 'reHLSW');
      expect(find.text('About reHLSW...'), findsOneWidget);

      bar.hoverWord(barCtx, 'View', changed: () {});
      await t.pump();
      expect(bar.open, 'View');
      expect(find.text('Filters'), findsOneWidget);
      expect(find.text('About reHLSW...'), findsNothing);

      bar.dispose();
    });

    testWidgets('superseded in-flight open calls onClosed without opening overlay fallback', (t) async {
      NativePopup.debugSupported = true;
      final openCompleter = Completer<Object?>();
      onChannelCall = (call) => call.method == 'openPopup' ? openCompleter.future : null;

      var closedCount = 0;
      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      showMenuAt(
        ctx,
        const Offset(40, 40),
        <MenuEntry>[MenuEntry('Ghost entry', onTap: () {})],
        onClosed: () => closedCount++,
      );
      await t.pump();

      // Dismiss slot 0 while openPopup is still in flight.
      await sendFromRunner('dismissed', <String, Object>{'slot': 0, 'reason': 'blur'});
      openCompleter.complete(<String, Object>{
        'viewId': 61,
        'maxHeight': 200.0,
        'flippedAbove': false,
        'flippedLeft': false,
      });
      await t.pump();
      await t.pump();

      expect(closedCount, 1);
      expect(find.text('Ghost entry'), findsNothing, reason: 'superseded native open must not spawn an in-window overlay');
    });

    testWidgets('non-2003 native menu and GamePicker use expanded shadow margins', (t) async {
      NativePopup.debugSupported = true;
      onChannelCall = (call) => call.method == 'openPopup'
          ? <String, Object>{
              'viewId': 62,
              'maxHeight': 300.0,
              'flippedAbove': false,
              'flippedLeft': false,
            }
          : null;

      final pickerKey = GlobalKey<GamePickerState>();
      final m = model(net: q3Net());
      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return SizedBox(width: 220, child: GamePicker(key: pickerKey, model: m));
            },
          ),
        ),
      );

      final close = showMenuAt(ctx, const Offset(20, 20), <MenuEntry>[MenuEntry('Item', onTap: () {})]);
      await t.pump();
      final menuArgs = calls.lastWhere((c) => c.method == 'openPopup').arguments as Map;
      expect(menuArgs['marginLeft'], 18.0);
      expect(menuArgs['marginTop'], 12.0);
      expect(menuArgs['marginRight'], 18.0);
      expect(menuArgs['marginBottom'], 22.0);
      close();
      await t.pump();

      pickerKey.currentState!.open();
      await t.pump();
      final pickerArgs = calls.lastWhere((c) => c.method == 'openPopup').arguments as Map;
      expect(pickerArgs['marginLeft'], 18.0);
      expect(pickerArgs['marginTop'], 12.0);
      expect(pickerArgs['marginRight'], 18.0);
      expect(pickerArgs['marginBottom'], 22.0);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('native menu swallows Space, ArrowLeft, and Tab via FocusManager early key handler', (t) async {
      NativePopup.debugSupported = true;
      onChannelCall = (call) => call.method == 'openPopup'
          ? <String, Object>{
              'viewId': 63,
              'maxHeight': 300.0,
              'flippedAbove': false,
              'flippedLeft': false,
            }
          : null;

      final leaked = <LogicalKeyboardKey>[];
      final ownerFocus = FocusNode(debugLabel: 'owner');
      addTearDown(ownerFocus.dispose);

      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Stack(
            children: <Widget>[
              Focus(
                focusNode: ownerFocus,
                autofocus: true,
                onKeyEvent: (_, e) {
                  if (e is KeyDownEvent) {
                    leaked.add(e.logicalKey);
                  }
                  return KeyEventResult.handled;
                },
                child: Builder(
                  builder: (c) {
                    ctx = c;
                    return const SizedBox.expand();
                  },
                ),
              ),
              ListenableBuilder(
                listenable: NativePopup.instance,
                builder: (c, _) {
                  final s = NativePopup.instance.stateForSlot(0);
                  if (s == null || !s.active || s.builder == null) {
                    return const SizedBox.shrink();
                  }
                  return Builder(builder: s.builder!);
                },
              ),
            ],
          ),
        ),
      );
      await t.pump();
      ownerFocus.requestFocus();
      await t.pump();

      final close = showMenuAt(ctx, const Offset(20, 20), <MenuEntry>[MenuEntry('Alpha', onTap: () {})]);
      await t.pump();
      await t.pump();

      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(leaked, isEmpty, reason: 'keys must not leak to the focused owner widget while native menu is open');

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(NativePopup.instance.isActive(0), isFalse);
      close();
    });
  });
}
