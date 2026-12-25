// 13 S24, S96: classic 2003, 2005 and 2007 skin kits from their FigCraft files, plus masks, dashes and Tahoma font.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/kit.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;

import 'skins_support.dart';

void main() {
  group('classic-kits-from-design', () {
    test('2003 Original exists in classicSkinThemes with exact designed colours and kit', () {
      const expected = <String, (String, bool, Color, Color, Color)>{
        '2003 Original': ('2003', true, Color(0xFF4C5844), Color(0xFF3E4637), Color(0xFF958831)),
      };
      for (final e in expected.entries) {
        final col = classicSkinThemes[e.key];
        expect(col, isNotNull, reason: '${e.key} missing from classicSkinThemes');
        final (classic, pixelArt, frame, list, sel) = e.value;
        expect(col!.kit, isNotNull, reason: '${e.key} lacks kit');
        expect(col.kit!.classic, classic);
        expect(col.kit!.pixelArt, pixelArt);
        expect(col.kit!.fontFamily, 'Tahoma');
        expect(col.frame, frame, reason: '${e.key} frame');
        expect(col.list, list, reason: '${e.key} list');
        expect(col.selection, sel, reason: '${e.key} selection');
        expect(col.accent, const Color(0xFFC4B550), reason: '${e.key} gold/maize accent');
      }
    });

    test('UiSettings switches cleanly to 2003 skin and theme', () {
      final settings = UiSettings.memory();
      for (final (skin, t1, t2) in const <(String, String, String?)>[
        ('2003', '2003 Original', null),
      ]) {
        settings.setSkin(skin);
        expect(settings.theme, t1);
        expect(settings.colors.kit?.classic, skin);
        expect(settings.colors.kit?.pixelArt, isTrue);
        if (t2 == null) {
          expect(settings.themeNames.where((n) => n.startsWith(skin)), <String>[t1]);
          continue;
        }
        settings.setTheme(t2);
        expect(settings.theme, t2);
        expect(settings.colors.kit?.classic, skin);
        expect(settings.colors.kit?.pixelArt, isFalse);
      }
    });

    test('every classic kit provides all core parts and cropped control dimensions', () {
      const common = <String>[
        'Window',
        'TitleBar',
        'CaptionButton',
        'Button/Default',
        'Button/Primary',
        'Field',
        'Combo',
        'Check',
        'Radio',
        'Tab',
        'ListHeader',
        'ListRow',
        'ScrollBar',
        'Panel',
        'MenuItem',
        'MenuPanel',
        'MenuSeparator',
      ];
      for (final name in const <String>['2003 Original']) {
        final kit = classicSkinThemes[name]!.kit!;
        for (final part in common) {
          expect(kit[part], isNotNull, reason: '$name missing $part');
        }
      }
      final k03 = classicSkinThemes['2003 Original']!.kit!;
      expect(k03.sizeOf('Button/Default')?.height, 24);
      expect(k03.sizeOf('Check'), const Size(13, 13));
      expect(k03.sizeOf('Radio'), const Size(12, 12));
      expect(k03.scrollLane, 17);
    });

    test('paintKit draws classic parts with vector masks, luminance masks, and dashed strokes', () {
      for (final (theme, set, props, sz) in const <(String, String, Map<String, String>, Size)>[
        ('2003 Original', 'Button/Default', {'State': 'Focus'}, Size(96, 24)),
      ]) {
        final col = classicSkinThemes[theme]!;
        final pick = col.kit!.pick(set, props)!;
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec);
        paintKit(canvas, pick.root, Offset.zero & sz, col);
        final pic = rec.endRecording();
        final img = pic.toImageSync(sz.width.ceil(), sz.height.ceil());
        expect(img.width, sz.width.ceil());
        img.dispose();
        pic.dispose();
      }
    });

    test('RehlswTextStyles uses kit fontFamily when provided', () {
      final styles = RehlswTextStyles(RehlswMetrics.design, fontFamily: 'Tahoma');
      expect(styles.body.fontFamily, 'Tahoma');
      expect(styles.list.fontFamily, 'Tahoma');
      expect(styles.title.fontFamily, 'Tahoma');
      final def = RehlswTextStyles(RehlswMetrics.design);
      expect(def.body.fontFamily, RehlswTextStyles.family);
    });
  });

  testWidgets('2003 with longer words: the page is open exactly under the chosen tab, labels end before their fields', (t) async {
    final (m, _, _) = await pumpSkin(t, '2003', size: const Size(1500, 800), setUp: (ui) => ui.setFilters(true));
    Lang.use('Long', const <String, String>{
      'Internet': 'Internetserver weltweit',
      'Favorites': 'Lieblingsserver',
      'Latency': 'Verbindungslatenz',
      'Version': 'Versionsnummer',
    });
    addTearDown(() => Lang.use('English', const <String, String>{}));
    for (final (tab, name) in const <(ServersTab, String)>[(ServersTab.internet, 'Internet'), (ServersTab.lists, 'Favorites'), (ServersTab.history, 'History')]) {
      m.setTab(tab);
      await t.pump();
      await t.pump();
      final page = find.byWidgetPredicate((w) => w is CustomPaint && '${w.foregroundPainter.runtimeType}' == '_ClassicPageBevelPainter');
      final dynamic edge = t.widget<CustomPaint>(page).foregroundPainter;
      final r = t.getRect(find.byKey(ValueKey<String>('classic-tab:$name')));
      // ignore: avoid_dynamic_calls
      expect(t.getRect(page).left + (edge.gapStart as double), closeTo(r.left + 1, 0.01), reason: name);
      // ignore: avoid_dynamic_calls
      expect(edge.gapWidth as double, closeTo(r.width - 2, 0.01), reason: name);
    }
    m.setTab(ServersTab.internet);
    await t.pump();
    final bar = find.byKey(const ValueKey<String>('classic-filters'));
    for (final (label, field) in const <(String, String)>[('Latency', 'filter:latency'), ('Version', 'filter:version')]) {
      final text = find.descendant(of: bar, matching: find.byWidgetPredicate((w) => w is Label && w.text == label));
      expect(t.getRect(text).right, lessThanOrEqualTo(t.getRect(find.byKey(ValueKey<String>(field))).left), reason: label);
    }
    await settle(t);
  });

  testWidgets('2003 Favorites: a notice told with the rows alone shows after the buttons', (t) async {
    final (m, _, _) = await pumpSkin(t, '2003');
    m.setTab(ServersTab.lists);
    await t.pump();
    m.note = 'Rows told this.';
    m.rowsTouched();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('quickadd-note')), findsOneWidget);
    await settle(t);
  });
}
