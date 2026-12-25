// Checks of the UX findings fixed in the lane ux-fix (2026-12-08, docs/qa/2026-12-07/ux-sweep.md) that the crawler's
// baseline lines do not hold: keyboard reach, places, colours. Each test names the rule, then the finding.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart' show ServersTab;
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart' show classicSkinThemes;
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart' show naturalCompare;
import 'package:rehlsw/ui/servers/join_dialogs.dart' show showTrayNotice;
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList, lastConnectedColumn;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show DialogHost;
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;

import '../model_test.dart' show q3;
import '../skins_support.dart' show everySkin, retroThemes, useSkin;
import '../support.dart' show model;
import 'ux_world.dart';

/// Opens [window] of the crawler's scenes in [look] and runs [check]; the scene is closed after it.
Future<void> inScene(WidgetTester t, String look, String window, Future<void> Function(UxWorld w) check, {Size size = uxSize, int textStep = 0}) async {
  final fx = <String>[], log = <String>[];
  uxSeams(t, fx, log);
  addTearDown(t.view.reset);
  final s = uxScenes.firstWhere((s) => s.window == window);
  final w = await uxOpen(t, look, s, fx, log, size: size, textStep: textStep);
  await check(w);
  await uxClose(t, w);
}

void main() {
  for (final look in <String>['reHLSW', ...retroThemes]) {
    testWidgets('13 S56a UX-03 $look: Tab reaches the Rcon command line while it takes commands, never while it is off', (t) async {
      await inScene(t, look, 'servers-rcon', (w) async {
        final edit = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('rcon:input')), matching: find.byType(EditableText)));
        expect(edit.readOnly, isTrue, reason: 'no connection: the command line is off');
        expect(edit.focusNode.canRequestFocus, isFalse);
      });
      await inScene(t, look, 'servers-rcon-on', (w) async {
        final edit = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('rcon:input')), matching: find.byType(EditableText)));
        var reached = false;
        for (var i = 0; i < 120 && !reached; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pump();
          reached = identical(FocusManager.instance.primaryFocus, edit.focusNode);
        }
        expect(reached, isTrue, reason: '$look: Tab reaches the command line');
      });
    });
  }

  testWidgets('13 S100 UX-41 reHLSW: Server sources opens without legacy backend switch', (t) async {
    await inScene(t, 'reHLSW', 'sources', (w) async {
      expect(find.byKey(const ValueKey<String>('sources-window')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('sources:service')), findsNothing);
    });
  });

  for (final look in everySkin) {
    testWidgets('01 rule 11b UX-42 $look: Game files: the Problem row stands above the code line, never under it', (t) async {
      await inScene(t, look, 'game-files', (w) async {
        final mark = t.getRect(find.byKey(const ValueKey<String>('game-files:mark')));
        for (final k in <String>['game-files:problem', 'game-files:problem-label']) {
          final r = t.getRect(find.byKey(ValueKey<String>(k)));
          expect(r.bottom, lessThanOrEqualTo(mark.top), reason: '$look: $k ($r) runs into the code line ($mark)');
        }
      });
    });
  }

  for (final look in <String>['reHLSW', ...retroThemes]) {
    testWidgets('13 S100h UX-48 $look: Game files and What\'s New keep a gap between title bar and heading', (t) async {
      for (final (win, head) in <(String, String)>[('game-files', 'game-files:head'), ('whats-new', 'whats-new:head')]) {
        await inScene(t, look, win, (w) async {
          final h = t.getRect(find.byKey(ValueKey<String>(head)));
          final bar = t.getRect(find.byType(TitleBar).last).bottom;
          expect(h.top - bar, greaterThanOrEqualTo(4), reason: '$look $win: heading at ${h.top}, title bar ends at $bar');
        });
      }
    });
  }

  for (final look in <String>['reHLSW', 'Retro Dark']) {
    testWidgets('design rules (states) UX-44 $look: a button that cannot act looks off in every dialog', (t) async {
      for (final win in <String>['game-options', 'install', 'license', 'server-lists', 'ignored-servers']) {
        await inScene(t, look, win, (w) async {
          var off = 0;
          for (final e in find.byType(SkinButton).evaluate()) {
            final b = e.widget as SkinButton;
            if (b.onTap != null || b.label == null) {
              continue;
            }
            off++;
            final fades = find.descendant(of: find.byWidget(b), matching: find.byType(Opacity));
            final faded = fades.evaluate().any((o) => (o.widget as Opacity).opacity < 1);
            expect(faded, isTrue, reason: '$look $win: "${b.label}" is off and drawn as on');
          }
          expect(off, greaterThan(0), reason: '$look $win: the sample state has a button that is off');
        });
      }
    });
  }

  for (final look in retroThemes) {
    testWidgets('13 S100e UX-47 $look: the Server list box names Favorites once', (t) async {
      await inScene(t, look, 'servers-lists', (w) async {
        final box = find.byWidgetPredicate((x) => x.runtimeType.toString() == '_SourceBox');
        final b = t.widget(box) as dynamic;
        // ignore: avoid_dynamic_calls
        expect(b.source, 'Favorites');
        // ignore: avoid_dynamic_calls
        expect(b.second, isNot('Favorites'), reason: 'the tab\'s name and the list\'s name: "Favorites   Favorites"');
      });
    });
  }

  // reHLSW Retro has no tab at the list foot (13 S100q: the opener under the list, `retro_preview_opener_test`)
  for (final look in <String>['reHLSW']) {
    testWidgets('05 L34b UX-40 $look: no row is drawn under the Preview tab at the list foot', (t) async {
      // a low window: more rows than fit, the list scrolled to its top
      await inScene(t, look, 'servers', size: const Size(1200, 520), (w) async {
        final tab = t.getRect(find.byKey(const ValueKey<String>('info-tab')));
        final list = t.getRect(find.byKey(const ValueKey<String>('header:servers')));
        expect(w.model.view.length, greaterThan(0));
        final pic = await uxShot(t);
        final width = t.view.physicalSize.width.round();
        int at(int x, int y) => (pic[(y * width + x) * 4] << 16) | (pic[(y * width + x) * 4 + 1] << 8) | pic[(y * width + x) * 4 + 2];
        // beside the tab, as high as it: the list's ground only (row text there means a row runs under the tab)
        final colours = <int>{};
        for (var y = tab.top.ceil() + 2; y < tab.bottom.floor() - 2; y++) {
          for (var x = tab.right.ceil() + 4; x < tab.right.ceil() + 400 && x < list.right - 30; x++) {
            colours.add(at(x, y));
          }
        }
        expect(colours.length, 1, reason: '$look: ${colours.length} colours beside the tab at $tab: a row is drawn under it');
      });
    });
  }

  for (final look in <String>['reHLSW', '2003']) {
    testWidgets('13 S52c UX-43 $look: the tray notice in its own window measures its whole height: Close is never cut', (t) async {
      // the dialog's own window, first opened 260 high (showTrayNotice): the window takes the size the dialog reports
      t.view.physicalSize = const Size(346, 260);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final sizes = <Size>[];
      late BuildContext ctx;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: look == 'reHLSW' ? RehlswColors.dark : classicSkinThemes['$look Original']!,
            metrics: RehlswMetrics.design,
            child: DialogHost(
              sizes: sizes,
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
        ),
      );
      final shown = showTrayNotice(ctx);
      await t.pump();
      await t.pump();
      expect(sizes, isNotEmpty, reason: 'the dialog told its window a size');
      final close = t.getRect(find.byKey(const ValueKey<String>('join-button:Close')));
      expect(close.bottom, lessThanOrEqualTo(sizes.last.height), reason: '$look: Close ends at ${close.bottom}, the window is ${sizes.last.height} high');
      expect(sizes.last.height, greaterThan(close.bottom - 1));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await shown;
    });
  }

  testWidgets('05 L2b UX-11 reHLSW: Remove follows the chosen row, Add the paste box, Reset the filters', (t) async {
    await inScene(t, 'reHLSW', 'servers-lists', (w) async {
      SkinButton b(String k) => t.widget<SkinButton>(find.byKey(ValueKey<String>(k)));
      await t.runAsync(() => w.model.addServers(w.model.lists.current, '198.51.100.7:27960'));
      await t.pump();
      expect(w.model.view, isNotEmpty, reason: 'the list has a row');
      w.model.select(w.model.view.first);
      await t.pump();
      expect(b('button:remove').onTap, isNotNull, reason: 'a chosen row: Remove acts');
      w.model.select(null);
      await t.pump();
      expect(b('button:remove').onTap, isNull, reason: 'no row: nothing to remove');
      expect(b('paste-add').onTap, isNull, reason: 'an empty box: nothing to add');
      await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('paste-field')), matching: find.byType(EditableText)), '198.51.100.7:27960');
      await t.pump();
      expect(b('paste-add').onTap, isNotNull, reason: 'an address typed: Add acts');
    });
    await inScene(t, 'reHLSW', 'servers-filters', (w) async {
      Widget reset() => t.widget(find.byKey(const ValueKey<String>('filter:reset')));
      expect((reset() as dynamic).onTap, isNull, reason: 'the filters stand as Reset leaves them');
      w.model.setFilters(notFull: true);
      await t.pump();
      expect((reset() as dynamic).onTap, isNotNull, reason: 'a filter set: Reset acts');
    });
  });

  test('06 S8b UX-13 cells compare as a reader expects: numbers by value, text without case', () {
    final cells = <String>['10', '9', '-3', 'b', 'A', '', 'x2', 'x10']..sort(naturalCompare);
    expect(cells, <String>['', '-3', '9', '10', 'A', 'b', 'x2', 'x10']);
  });

  for (final look in <String>['reHLSW', 'Retro Dark']) {
    testWidgets('06 S8b UX-13 $look: a click on a players title sorts the rows, a second click turns them', (t) async {
      await inScene(t, look, 'servers-info', (w) async {
        final table = find.byKey(const ValueKey<String>('table:players'));
        expect(table, findsOneWidget);
        String firstName() {
          final texts = find.descendant(of: table, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data ?? '').toList();
          return texts.join('|');
        }
        final before = firstName();
        final head = t.getRect(find.byKey(const ValueKey<String>('header:players')));
        // the first title (#) and its column: a click a little inside it
        await t.tapAt(Offset(head.left + 12, head.center.dy));
        await t.pump();
        final asc = firstName();
        await t.tapAt(Offset(head.left + 12, head.center.dy));
        await t.pump();
        final desc = firstName();
        expect(<String>{before, asc, desc}.length, greaterThan(1), reason: '$look: the clicks changed nothing');
        expect(asc, isNot(desc), reason: '$look: the second click turns the direction');
      });
    });
  }

  for (final look in <String>['2003']) {
    testWidgets('05 L22e UX-45 $look: History\'s Last connected shows its title and values whole', (t) async {
      await inScene(t, look, 'servers-history', (w) async {
        // a server joined twelve times: "Today 12:00 (12x)"
        for (var i = 0; i < 11; i++) {
          w.model.history.record(q3, '198.51.100.10', 27960, 0, 'Frag Arena');
        }
        w.model
          ..setTab(ServersTab.internet)
          ..setTab(ServersTab.history);
        await t.pump();
        final list = t.widget<ServerList>(find.byType(ServerList));
        final ctl = list.controller;
        final style = PixelFont.resolve(RehlswTheme.textOf(t.element(find.byType(ServerList))).list);
        double width(String s) {
          final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)..layout();
          final x = tp.width;
          tp.dispose();
          return x;
        }
        // the title with the room of its sort mark (History sorts by Last connected, 05 L15c)
        var need = width(lastConnectedColumn.title) + 14;
        for (final r in w.model.view) {
          need = need > width(w.model.lastConnectedOf(r)) ? need : width(w.model.lastConnectedOf(r));
        }
        expect(w.model.view, isNotEmpty);
        expect(ctl.width('Version'), greaterThanOrEqualTo(need), reason: '$look: Last connected is ${ctl.width('Version')} wide, its texts need $need');
      });
    });
  }

  /// WCAG contrast of two colours.
  double contrast(Color a, Color b) {
    double lum(Color c) {
      double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    final x = lum(a), y = lum(b);
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  for (final look in <String>['reHLSW', ...retroThemes]) {
    test('design rules (contrast) UX-53 $look: readable text has at least 4.5:1 on its grounds', () {
      final m = model();
      useSkin(m, look);
      final c = UiSettings(m.settings).colors;
      for (final (role, ink) in <(String, Color)>[('text', c.text), ('secondary', c.textSecondary), ('muted', c.textMuted)]) {
        for (final (ground, g) in <(String, Color)>[('content', c.content), ('sidebar', c.sidebar), ('list', c.list)]) {
          expect(contrast(ink, g), greaterThanOrEqualTo(4.5), reason: '$look: $role on $ground is ${contrast(ink, g).toStringAsFixed(2)}:1');
        }
      }
      // disabled text stays visibly dimmer than the muted hints
      expect(contrast(c.textDisabled, c.content), lessThan(contrast(c.textMuted, c.content)), reason: '$look: disabled text as bright as hints');
    });
  }
}
