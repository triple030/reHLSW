import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _RecordingDesktop extends StubDesktopPlatform {
  final List<String> opened = <String>[];

  @override
  void openHttpsUrl(String url) => opened.add(url);
}

List<(String text, TextStyle style)> _collectSpans(InlineSpan span, TextStyle parent) {
  final out = <(String, TextStyle)>[];
  if (span is! TextSpan) {
    return out;
  }
  final eff = span.style == null ? parent : parent.merge(span.style);
  final text = span.text ?? '';
  if (text.isNotEmpty) {
    out.add((text, eff));
  }
  for (final child in span.children ?? const <InlineSpan>[]) {
    out.addAll(_collectSpans(child, eff));
  }
  return out;
}

Color _nearestBg(Element element) {
  Color? found;
  element.visitAncestorElements((a) {
    final w = a.widget;
    final col = switch (w) {
      ColoredBox(:final color) => color,
      DecoratedBox(:final decoration) when decoration is BoxDecoration && decoration.color != null => decoration.color,
      _ => null,
    };
    if (col != null && col.a > 0) {
      found = col;
      return false;
    }
    return true;
  });
  return found ?? const Color(0xFF000000);
}

void main() {
  final aaThemes = <String, RehlswColors>{
    'reHLSW Dark': RehlswColors.dark,
    'reHLSW Bright': RehlswColors.bright,
    for (final p in ColourModel.presets) p.name: ColourModel.colours(p.values, p, name: p.name),
  };

  for (final entry in aaThemes.entries) {
    testWidgets('Steam API key link meets WCAG AA (>= 4.5:1) in ${entry.key}', (t) async {
      final desktop = _RecordingDesktop();
      final ctl = SettingsController(
        ui: UiSettings(plat.Settings()),
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        desktop: desktop,
        initialTab: SettingsTab.masters,
      );
      addTearDown(ctl.dispose);
      ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) => g.isSteamAll));

      await t.pumpWidget(
        RehlswHost(
          colors: entry.value,
          child: SizedBox(
            width: SettingsWindow.defaultSize.width,
            height: SettingsWindow.defaultSize.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'halflife', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();

      final linkFinder = find.byKey(const ValueKey<String>('settings:steam-apikey-link'));
      expect(linkFinder, findsOneWidget);

      final richFinder = find.descendant(of: linkFinder, matching: find.byType(RichText));
      expect(richFinder, findsOneWidget);
      final richElement = richFinder.evaluate().single;
      final bg = _nearestBg(richElement);
      expect(bg, entry.value.content);
      final effectiveBg = Color.alphaBlend(bg, entry.value.isDark ? const Color(0xFF08090C) : const Color(0xFFE8E9EB));

      final rich = t.widget<RichText>(richFinder);
      final spans = _collectSpans(rich.text, const TextStyle());
      expect(rich.text.toPlainText(), 'Get one: steamcommunity.com/dev/apikey');

      final prefixSpan = spans.firstWhere((s) => s.$1.contains('Get one:'));
      final urlSpan = spans.firstWhere((s) => s.$1.contains('steamcommunity.com/dev/apikey'));

      final prefixRatio = ColourModel.contrast(prefixSpan.$2.color!, effectiveBg);
      final urlRatio = ColourModel.contrast(urlSpan.$2.color!, effectiveBg);
      expect(prefixRatio, greaterThanOrEqualTo(4.5), reason: '${entry.key} prefix contrast was ${prefixRatio.toStringAsFixed(2)}:1');
      expect(urlRatio, greaterThanOrEqualTo(4.5), reason: '${entry.key} link contrast was ${urlRatio.toStringAsFixed(2)}:1');
      expect(urlSpan.$2.decoration, TextDecoration.underline);
    });
  }

  for (final colors in <RehlswColors>[RehlswColors.dark, RehlswColors.bright]) {
    testWidgets('Steam API key link hover, cursor, and click behavior in ${colors.name}', (t) async {
      final desktop = _RecordingDesktop();
      final ctl = SettingsController(
        ui: UiSettings(plat.Settings()),
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        desktop: desktop,
        initialTab: SettingsTab.masters,
      );
      addTearDown(ctl.dispose);
      ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) => g.isSteamAll));

      await t.pumpWidget(
        RehlswHost(
          colors: colors,
          child: SizedBox(
            width: SettingsWindow.defaultSize.width,
            height: SettingsWindow.defaultSize.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'halflife', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();

      final linkFinder = find.byKey(const ValueKey<String>('settings:steam-apikey-link'));
      expect(
        find.descendant(
          of: linkFinder,
          matching: find.byWidgetPredicate((w) => w is MouseRegion && w.cursor == SystemMouseCursors.click),
        ),
        findsOneWidget,
      );

      TextStyle urlStyle() {
        final rich = t.widget<RichText>(find.descendant(of: linkFinder, matching: find.byType(RichText)));
        return _collectSpans(rich.text, const TextStyle()).firstWhere((s) => s.$1.contains('steamcommunity.com/dev/apikey')).$2;
      }

      final restStyle = urlStyle();
      expect(restStyle.color, colors.link);
      expect(restStyle.decoration, TextDecoration.underline);
      expect(restStyle.decorationColor!.a, lessThan(1.0));

      final gesture = await t.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(t.getCenter(linkFinder));
      await t.pumpAndSettle();

      final hoverStyle = urlStyle();
      expect(hoverStyle.color, colors.text);
      expect(hoverStyle.decoration, TextDecoration.underline);
      expect(hoverStyle.decorationColor, colors.text);
      expect(ColourModel.contrast(hoverStyle.color!, colors.content), greaterThanOrEqualTo(4.5));

      await t.tap(linkFinder);
      await t.pump();
      expect(desktop.opened, <String>['https://steamcommunity.com/dev/apikey']);
    });
  }

  testWidgets('Steam API key link uses classic link and high-contrast prefix in 2003 Original', (t) async {
    final desktop = _RecordingDesktop();
    final s = plat.Settings()
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    final ctl = SettingsController(
      ui: UiSettings(s),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      desktop: desktop,
      initialTab: SettingsTab.masters,
    );
    addTearDown(ctl.dispose);
    ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) => g.isSteamAll));

    await t.pumpWidget(
      RehlswHost(
        colors: classic2003Original,
        child: SizedBox(
          width: SettingsWindow.size2003.width,
          height: SettingsWindow.size2003.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'halflife', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();

    final linkFinder = find.byKey(const ValueKey<String>('settings:steam-apikey-link'));
    final rich = t.widget<RichText>(find.descendant(of: linkFinder, matching: find.byType(RichText)));
    final spans = _collectSpans(rich.text, const TextStyle());
    final prefixSpan = spans.firstWhere((s) => s.$1.contains('Get one:'));
    final urlSpan = spans.firstWhere((s) => s.$1.contains('steamcommunity.com/dev/apikey'));

    expect(prefixSpan.$2.color, classic2003Original.text);
    expect(ColourModel.contrast(prefixSpan.$2.color!, classic2003Original.content), greaterThanOrEqualTo(4.5));
    expect(urlSpan.$2.color, classic2003Original.link);
    expect(urlSpan.$2.decoration, TextDecoration.underline);
  });
}
