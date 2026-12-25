import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/main.dart' show handleTrayAction;
import 'package:rehlsw/theme/shadows.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  testWidgets(
    'WindowFrame drops shadow margins, shadow painter, and corner radius when composited is false',
    (t) async {
      final win = NativeWindow.instance;
      final prevComposited = win.composited.value;
      final prevMaximized = win.maximized.value;
      addTearDown(() {
        win.composited.value = prevComposited;
        win.maximized.value = prevMaximized;
      });
      win.composited.value = true;
      win.maximized.value = false;

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: const WindowFrame(child: SizedBox()),
          ),
        ),
      );

      final frameFinder = find.byKey(const ValueKey<String>('window-frame'));
      final shadowFinder = find.byKey(const ValueKey<String>('window-shadow'));
      final clipFinder = find.descendant(of: frameFinder, matching: find.byType(ClipRRect));

      Padding outerPadding() => t.widget<Padding>(
        find.ancestor(of: frameFinder, matching: find.byType(Padding)).first,
      );

      // Composited (Windows 10/11): keeps shadow margins, shadow painter, and rounded corners.
      expect(outerPadding().padding, shadowMargins);
      expect(shadowFinder, findsOneWidget);
      expect(t.widget<ClipRRect>(clipFinder).borderRadius, BorderRadius.circular(RehlswSize.radiusWindow));

      // Non-composited (Windows 7 / DWM off): zero padding, no shadow painter, square 1 px border.
      win.composited.value = false;
      await t.pump();

      expect(outerPadding().padding, EdgeInsets.zero);
      expect(shadowFinder, findsNothing);
      expect(t.widget<ClipRRect>(clipFinder).borderRadius, BorderRadius.zero);

      final borderBoxes = t
          .widgetList<DecoratedBox>(find.descendant(of: frameFinder, matching: find.byType(DecoratedBox)))
          .where((b) {
            final d = b.decoration;
            return d is BoxDecoration && d.border == Border.all(color: windowInnerEdge(RehlswColors.dark));
          })
          .toList();
      expect(borderBoxes, hasLength(1));
      expect((borderBoxes.single.decoration as BoxDecoration).borderRadius, BorderRadius.zero);

      // Restoring composited restores shadow margins, shadow painter, and rounded corners.
      win.composited.value = true;
      await t.pump();

      expect(outerPadding().padding, shadowMargins);
      expect(shadowFinder, findsOneWidget);
      expect(t.widget<ClipRRect>(clipFinder).borderRadius, BorderRadius.circular(RehlswSize.radiusWindow));
    },
    skip: !NativeWindow.custom,
  );

  testWidgets(
    'WindowFrame honors composited=false returned from native setFrame channel call',
    (t) async {
      const channel = MethodChannel('rehlsw/window');
      final win = NativeWindow.instance;
      final prevComposited = win.composited.value;
      final prevMaximized = win.maximized.value;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setFrame') {
          return false;
        }
        return null;
      });
      addTearDown(() {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        win.composited.value = prevComposited;
        win.maximized.value = prevMaximized;
      });
      win.composited.value = true;
      win.maximized.value = false;

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: const WindowFrame(child: SizedBox()),
          ),
        ),
      );
      await t.pump();

      expect(win.composited.value, isFalse);
      final frameFinder = find.byKey(const ValueKey<String>('window-frame'));
      final outerPadding = t.widget<Padding>(
        find.ancestor(of: frameFinder, matching: find.byType(Padding)).first,
      );
      expect(outerPadding.padding, EdgeInsets.zero);
      expect(find.byKey(const ValueKey<String>('window-shadow')), findsNothing);
    },
    skip: !NativeWindow.custom,
  );

  test('handleTrayAction closedToTray skips trayNotice when non-composited', () async {
    final win = NativeWindow.instance;
    final prevComposited = win.composited.value;
    final prevNotice = WindowViews.instance.trayNotice;
    addTearDown(() {
      win.composited.value = prevComposited;
      WindowViews.instance.trayNotice = prevNotice;
    });

    var noticeCalls = 0;
    WindowViews.instance.trayNotice = () async {
      noticeCalls++;
      return true;
    };

    Future<bool?> gatedNotice() => win.composited.value
        ? (WindowViews.instance.trayNotice?.call() ?? Future<bool?>.value())
        : Future<bool?>.value();

    final settings = plat.Settings();
    var saves = 0;

    // Non-composited mode: closedToTray returns null without invoking trayNotice or mutating settings.
    win.composited.value = false;
    handleTrayAction(
      'closedToTray',
      settings: settings,
      saveSoon: () => saves++,
      showNotice: gatedNotice,
      openGames: () {},
      openSettings: () {},
      onExit: () {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(noticeCalls, 0);
    expect(settings.hideTrayNotice, isFalse);
    expect(saves, 0);

    // Composited mode: closedToTray invokes trayNotice and persists the result.
    win.composited.value = true;
    handleTrayAction(
      'closedToTray',
      settings: settings,
      saveSoon: () => saves++,
      showNotice: gatedNotice,
      openGames: () {},
      openSettings: () {},
      onExit: () {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(noticeCalls, 1);
    expect(settings.hideTrayNotice, isTrue);
    expect(saves, 1);
  });
}
