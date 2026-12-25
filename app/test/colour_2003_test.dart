// The colour sliders under 2003 Original (13 S85b, S85e): each slider moves only what its label says.
import 'dart:convert';

import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/widgets.dart' hide Image;
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/settings/settings_2003.dart' show Tab2003;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'skins_support.dart';
import 'support.dart' show catalog;

String hex(Color c) => c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();

/// Largest 8 bit step between two colours.
int gap(Color a, Color b) => <int>[
  ((a.r - b.r) * 255).round().abs(),
  ((a.g - b.g) * 255).round().abs(),
  ((a.b - b.b) * 255).round().abs(),
  ((a.a - b.a) * 255).round().abs(),
].reduce((x, y) => x > y ? x : y);

double hueGap(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

/// The window colours of 2003 (Color intensity, Hue, Brightness).
const List<String> surfaces = <String>[
  'content', 'list', 'frame', 'etch-light', 'etch-dark', 'scroll-track', //
  'surface/window', 'surface/list', 'surface/title', 'frame/light', 'frame/dark', 'scroll/track',
];

/// The gold family of 2003 (Button intensity).
const List<String> gold = <String>['accent', 'selection', 'check-on', 'focus', 'star', 'accent/gold', 'selection/fill'];

/// Colours that never move (pings, busy, warning).
const List<String> signals = <String>['ping-good', 'ping-medium', 'ping-bad', 'bar', 'success', 'danger', 'data/online', 'data/ping-bar', 'data/busy'];

Color roleOf(RehlswColors c, String r) => c.role(r) ?? (throw ArgumentError(r));

void main() {
  const base = classic2003Original;
  final from = ColourModel.presetOf(base).values;
  RehlswColors moved(ColourValues to) => ColourModel.shift(base, from, to);

  group('13 S85e model', () {
    test('13 S85e Button intensity moves the gold family only, never the window colours', () {
      for (final b in <double>[0, 0.3, 1]) {
        final c = moved(from.copyWith(buttons: b));
        for (final r in surfaces) {
          expect(hex(roleOf(c, r)), hex(roleOf(base, r)), reason: 'buttons $b: $r');
        }
        for (final r in <String>['text', 'text-secondary', 'text/primary', 'text/dim']) {
          expect(gap(roleOf(c, r), roleOf(base, r)), lessThanOrEqualTo(1), reason: 'buttons $b: $r');
        }
      }
      final grey = moved(from.copyWith(buttons: 0));
      for (final r in gold) {
        expect(ColourModel.oklch(roleOf(grey, r)).c, lessThan(0.005), reason: 'buttons 0: $r grey');
      }
      final full = moved(from.copyWith(buttons: 1));
      for (final r in gold) {
        final now = ColourModel.oklch(roleOf(full, r)), was = ColourModel.oklch(roleOf(base, r));
        expect(now.c, greaterThan(was.c), reason: 'buttons 1: $r stronger');
        expect(hueGap(now.h, was.h), lessThan(3), reason: 'buttons 1: $r keeps its hue');
      }
    });

    test('13 S85e Color intensity moves the window colours, never the gold family', () {
      final grey = moved(from.copyWith(intensity: 0));
      for (final r in surfaces) {
        expect(ColourModel.oklch(roleOf(grey, r)).c, lessThan(0.005), reason: 'intensity 0: $r grey');
      }
      for (final r in gold) {
        expect(hex(roleOf(grey, r)), hex(roleOf(base, r)), reason: 'intensity 0: $r');
      }
      final full = moved(from.copyWith(intensity: 1));
      for (final r in <String>['content', 'list', 'frame/light']) {
        expect(ColourModel.oklch(roleOf(full, r)).c, greaterThan(ColourModel.oklch(roleOf(base, r)).c), reason: 'intensity 1: $r');
      }
    });

    test('13 S85e Hue turns the window colours; pings, busy and warning stay', () {
      final c = moved(from.copyWith(hue: (from.hue + 120) % 360));
      for (final r in <String>['content', 'list', 'frame/light', 'frame/dark', 'scroll/track']) {
        final now = ColourModel.oklch(roleOf(c, r)).h, was = ColourModel.oklch(roleOf(base, r)).h;
        expect(hueGap(now, (was + 120) % 360), lessThan(8), reason: r);
      }
      for (final r in signals) {
        expect(hex(roleOf(c, r)), hex(roleOf(base, r)), reason: r);
      }
    });

    test('13 S85e Brightness past 56.5 % flips the 2003 text dark: white, primary, dim and gold stay readable', () {
      for (final br in <double>[0.6, 0.85, 1]) {
        final c = moved(from.copyWith(brightness: br));
        for (final r in <String>['text/white', 'text/primary', 'text/dim', 'accent/gold', 'accent', 'link']) {
          expect(ColourModel.contrast(roleOf(c, r), c.content), greaterThan(3), reason: 'brightness $br: $r on the ground');
        }
        // the gold keeps following Button intensity
        final grey = moved(from.copyWith(brightness: br, buttons: 0));
        expect(ColourModel.oklch(roleOf(grey, 'accent/gold')).c, lessThan(0.005), reason: 'brightness $br');
      }
    });

    test('13 S85b the base values give every colour back (2003)', () {
      for (final name in <String>['2003 Original']) {
        final b = classicSkinThemes[name]!;
        final same = ColourModel.shift(b, ColourModel.presetOf(b).values, ColourModel.presetOf(b).values);
        final bad = <String>[];
        b.mapColors(name, (r, col) {
          if (gap(same.role(r) ?? col, col) > 1) {
            bad.add('$r ${hex(col)} -> ${hex(same.role(r)!)}');
          }
          return col;
        });
        expect(bad, isEmpty, reason: name);
      }
    });
  });

  group('13 S85e settings', () {
    UiSettings ui2003([plat.Settings? s]) {
      final ui = UiSettings(s ?? plat.Settings());
      if (s == null) {
        ui.setSkin('2003');
      }
      return ui;
    }

    test('13 S85e each slider writes its own key; skin stays; saved values come back at start', () {
      final s = plat.Settings();
      final ui = ui2003(s)..setSkin('2003');
      expect(ui.theme, '2003 Original');
      final v = ui.colourValues;
      for (final (key, to) in <(String, ColourValues)>[
        ('ui.colour.buttons', v.copyWith(buttons: 0.2)),
        ('ui.colour.intensity', v.copyWith(buttons: 0.2, intensity: 0.3)),
        ('ui.colour.hue', v.copyWith(buttons: 0.2, intensity: 0.3, hue: 200)),
        ('ui.colour.brightness', v.copyWith(buttons: 0.2, intensity: 0.3, hue: 200, brightness: 0.3)),
      ]) {
        final before = <String, String>{for (final k in <String>['ui.colour.hue', 'ui.colour.brightness', 'ui.colour.intensity', 'ui.colour.buttons']) k: s.get(k)};
        ui.setColourValues(to);
        for (final e in before.entries) {
          if (e.key == key) {
            expect(s.get(e.key), isNot(e.value), reason: key);
          } else if (e.value.isNotEmpty) {
            expect(s.get(e.key), e.value, reason: '$key moved ${e.key}');
          }
        }
        expect(ui.skin, '2003');
        expect(ui.theme, 'Custom');
        expect(ui.colors.kit, same(base.kit));
      }
      final again = UiSettings(plat.Settings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, Object?>));
      expect(again.colourValues.near(ui.colourValues), isTrue);
      expect(hex(again.colors.content), hex(ui.colors.content));
      expect(hex(again.colors.accent), hex(ui.colors.accent));
    });

    test('13 S85e Button intensity in the settings leaves the window ground; Reset gives 2003 Original back', () {
      final ui = ui2003();
      ui.setColourValues(ui.colourValues.copyWith(buttons: 0));
      expect(hex(ui.colors.content), hex(base.content));
      expect(hex(ui.colors.list), hex(base.list));
      expect(ColourModel.oklch(ui.colors.accent).c, lessThan(0.005));
      ui.setColourValues(ui.colourValues.copyWith(intensity: 0));
      expect(ColourModel.oklch(ui.colors.content).c, lessThan(0.005));
      expect(ui.coloursAtBase, isFalse);
      ui.resetColours();
      expect(ui.theme, '2003 Original');
      expect(ui.colors, same(base));
      expect(ui.coloursAtBase, isTrue);
    });

    test('13 S85e hostile values are clamped to the slider ranges', () {
      final s = plat.Settings();
      final ui = ui2003(s)..setSkin('2003');
      ui.setColourValues(ui.colourValues.copyWith(buttons: 0.5));
      for (final bad in <String>['NaN', 'Infinity', '-5', '1e9', 'abc', '']) {
        s
          ..set('ui.colour.hue', bad)
          ..set('ui.colour.brightness', bad)
          ..set('ui.colour.intensity', bad)
          ..set('ui.colour.buttons', bad);
        final v = ui.colourValues;
        expect(v.hue, inInclusiveRange(0, 360), reason: bad);
        for (final x in <double>[v.brightness, v.intensity, v.buttons]) {
          expect(x, inInclusiveRange(0, 1), reason: bad);
        }
        final c = ui.colors;
        expect(c.content.a, 1, reason: bad);
      }
    });
  });

  group('13 S85e on screen', () {
    /// The whole view as RGBA.
    Future<(int, List<int>)> grab(WidgetTester t, Size size) async {
      final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
      final img = await t.runAsync(() => layer.toImage(Offset.zero & size));
      final data = await t.runAsync(() => img!.toByteData());
      return (size.width.round(), data!.buffer.asUint8List().toList());
    }

    Color at((int, List<int>) g, Offset p) {
      final i = (p.dy.round() * g.$1 + p.dx.round()) * 4;
      return Color.fromARGB(g.$2[i + 3], g.$2[i], g.$2[i + 1], g.$2[i + 2]);
    }

    /// Colours inside [r] and how often.
    Map<int, int> census((int, List<int>) g, Rect r) {
      final out = <int, int>{};
      for (var y = r.top.round(); y < r.bottom.round(); y++) {
        for (var x = r.left.round(); x < r.right.round(); x++) {
          final c = at(g, Offset(x.toDouble(), y.toDouble())).toARGB32();
          out[c] = (out[c] ?? 0) + 1;
        }
      }
      return out;
    }

    double chromaAt((int, List<int>) g, Offset p) => ColourModel.oklch(at(g, p)).c;

    testWidgets('13 S85e Servers window: Button intensity leaves ground, list and buttons; Color intensity greys them', (t) async {
      final (m, ui, _) = await pumpSkin(t, '2003');
      await t.pump(const Duration(seconds: 3));
      m.select(m.view[2]);
      await t.pump();
      const size = Size(1200, 800);
      final button = t.getRect(skinButton('2003', 'Refresh all'));
      final face = button.topLeft + const Offset(4, 4);
      final row = t.getRect(find.byKey(ValueKey<String>('row:${m.view[2].key}')));
      final sel = Offset(row.left + 160, row.center.dy);
      final list = Offset(row.left + 300, row.top + 340);
      final ground = Offset(button.left - 40, button.center.dy);
      final base = await grab(t, size);
      expect(hex(at(base, ground)), hex(classic2003Original.content));
      expect(hex(at(base, list)), hex(classic2003Original.list));
      expect(hex(at(base, sel)), hex(classic2003Original.selection));
      expect(hex(at(base, face)), hex(classic2003Original.content));
      final label = census(base, button)[0xFFFFFFFF] ?? 0;
      expect(label, greaterThan(20), reason: 'white button label');

      ui.setColourValues(ui.colourValues.copyWith(buttons: 0));
      await t.pump();
      final b0 = await grab(t, size);
      for (final p in <Offset>[ground, list, face]) {
        expect(hex(at(b0, p)), hex(at(base, p)), reason: 'Button intensity 0 at $p');
      }
      expect(chromaAt(b0, sel), lessThan(0.005), reason: 'the selection goes grey');
      expect(census(b0, button)[0xFFFFFFFF], label, reason: 'button label kept');

      ui.setColourValues(ui.colourValues.copyWith(intensity: 0));
      await t.pump();
      final i0 = await grab(t, size);
      for (final p in <Offset>[ground, list, face]) {
        expect(chromaAt(i0, p), lessThan(0.005), reason: 'Color intensity 0 at $p');
      }
      expect(hex(at(i0, sel)), hex(at(b0, sel)), reason: 'Color intensity leaves the selection');
      expect(census(i0, button)[0xFFFFFFFF], label, reason: 'button label kept');

      ui.setColourValues(ui.colourValues.copyWith(intensity: 0.9, hue: 250));
      await t.pump();
      final h = await grab(t, size);
      expect(hueGap(ColourModel.oklch(at(h, ground)).h, 250), lessThan(10), reason: 'Hue turns the ground');

      ui.resetColours();
      await t.pump();
      final back = await grab(t, size);
      for (final p in <Offset>[ground, list, face, sel]) {
        expect(hex(at(back, p)), hex(at(base, p)), reason: 'Reset at $p');
      }
      await settle(t);
    });

    testWidgets('13 S85e Settings window: every cached 2003 picture follows each slider at once', (t) async {
      final ui = UiSettings.memory()..setSkin('2003');
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      const size = Size(600, 640);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(loadFonts);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: SettingsWindow.size2003.width,
                      height: SettingsWindow.size2003.height,
                      child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      final tab = t.getRect(find.byKey(const ValueKey<String>('settings-tab:interfaceTab')));
      final apply = t.getRect(find.byKey(const ValueKey<String>('settings:apply')));
      final check = t.getRect(find.byKey(const ValueKey<String>('settings:close-on-launch'))).topLeft + const Offset(6, 6);
      const ground = Offset(280, 350);
      // the old tab: the light edge on its left, the gold label
      final edge = tab.topLeft + const Offset(0, 10);
      final g0 = await grab(t, size);
      const c0 = classic2003Original;
      expect(hex(at(g0, ground)), hex(c0.content));
      expect(hex(at(g0, edge)), hex(c0.role('frame/light')!));
      expect(hex(at(g0, check)), hex(c0.list));
      expect(census(g0, tab)[c0.accent.toARGB32()] ?? 0, greaterThan(10), reason: 'gold tab label');

      // Button intensity: the gold label turns grey, the ground and the edges stay
      ui.setColourValues(ui.colourValues.copyWith(buttons: 0));
      await t.pump();
      final g1 = await grab(t, size);
      expect(census(g1, tab)[c0.accent.toARGB32()] ?? 0, 0, reason: 'no old gold left in the tab');
      final gold1 = ui.colors.role('accent/gold')!;
      expect(census(g1, tab)[gold1.toARGB32()] ?? 0, greaterThan(10), reason: 'the tab label in the new gold');
      expect(hex(at(g1, ground)), hex(at(g0, ground)));
      expect(hex(at(g1, edge)), hex(at(g0, edge)));
      expect(census(g1, apply)[0xFFFFFFFF], census(g0, apply)[0xFFFFFFFF]);

      // Color intensity: ground, edges, the check box well and the button face go grey at once
      ui.setColourValues(ui.colourValues.copyWith(intensity: 0));
      await t.pump();
      final g2 = await grab(t, size);
      for (final (name, p) in <(String, Offset)>[('ground', ground), ('tab edge', edge), ('check well', check), ('Apply face', apply.topLeft + const Offset(4, 4))]) {
        expect(chromaAt(g2, p), lessThan(0.005), reason: name);
      }
      expect(census(g2, tab)[gold1.toARGB32()] ?? 0, greaterThan(10), reason: 'Color intensity leaves the gold');
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('13 S85e cached pictures', () {
    // each part alone in its own layer: a slider step must give the picture a fresh build gives
    final parts = <String, Widget Function()>{
      'tab': () => Tab2003(label: 'Interface', selected: true, onTap: () {}),
      'gold button': () => PxButton('Change filters', gold: true, onTap: () {}),
      'check': () => const PxCheck('Server not full', checked: true),
      'button': () => PxButton('Apply', isDefault: true, onTap: () {}),
      'value': () => const PxValue('192.0.2.1:27960', lock: true),
    };
    for (final e in parts.entries) {
      testWidgets('13 S85e ${e.key}: every slider step repaints the cached picture', (t) async {
        final from = ColourModel.presetOf(classic2003Original).values;
        Future<List<int>> paint(ColourValues v, {required bool fresh}) async {
          if (fresh) {
            await t.pumpWidget(const SizedBox());
          }
          final c = ColourModel.shift(classic2003Original, from, v, name: 'Custom');
          await t.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: RehlswTheme(
                colors: c,
                metrics: RehlswMetrics.design,
                child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 200, height: 40, child: RepaintBoundary(key: const ValueKey<String>('b'), child: e.value()))),
              ),
            ),
          );
          final b = t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey<String>('b')));
          final img = await t.runAsync(b.toImage);
          final data = await t.runAsync(() => img!.toByteData());
          return data!.buffer.asUint32List().toList();
        }

        await t.runAsync(loadFonts);
        await paint(from, fresh: true);
        for (final v in <ColourValues>[from.copyWith(buttons: 0), from.copyWith(intensity: 0), from.copyWith(hue: 250), from.copyWith(brightness: 0.3)]) {
          final step = await paint(v, fresh: false);
          final cold = await paint(v, fresh: true);
          expect(step, cold, reason: 'buttons ${v.buttons} intensity ${v.intensity} hue ${v.hue} brightness ${v.brightness}');
        }
      });
    }
  });

  group('13 S85e slider wiring', () {
    Future<UiSettings> open(WidgetTester t, String skin) async {
      final ui = UiSettings.memory()..setSkin(skin);
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      t.view.physicalSize = const Size(700, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final size = ui.pxOld ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(width: size.width, height: size.height, child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {})),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      return ui;
    }

    for (final skin in <String>['reHLSW', '2003']) {
      testWidgets('13 S85e $skin: Customize theme opens Theme Editor and live-updates without changing skin', (t) async {
        final ui = await open(t, skin);
        expect(find.byKey(const ValueKey<String>('settings:theme-customize')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('settings:theme-import')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('dialog:theme-editor')), findsOneWidget);

        final beforeFrame = ui.colors.frame;
        final alphaRect = t.getRect(find.byKey(const ValueKey<String>('theme-ed:alpha')));
        await t.tapAt(Offset(alphaRect.left + 6 + (alphaRect.width - 12) * 0.4, alphaRect.center.dy));
        await t.pumpAndSettle();
        expect(ui.colors.frame, isNot(beforeFrame));
        expect(ui.skin, skin);

        await t.tap(find.byKey(const ValueKey<String>('theme-ed:cancel')));
        await t.pumpAndSettle();
        expect(ui.colors.frame, beforeFrame);
        expect(ui.skin, skin);
        await t.pump(const Duration(seconds: 1));
      });
    }
  });
}
