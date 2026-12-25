// 08 GD5a: the official install window is cut to the screen, its options list scrolls (wheel and keyboard) and the
// window can be sized in height, in every look.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';

import 'keyboard_windows_test.dart' show host;
import 'library_test.dart' show library;

const _looks = <String>['reHLSW', '2003', 'Retro Bright', 'Retro Dark'];

RehlswColors _colours(String look) => switch (look) {
  'reHLSW' || 'Retro Bright' => RehlswColors.bright,
  'Retro Dark' => RehlswColors.dark,
  _ => classicSkinThemes['$look Original']!,
};

bool _old(String look) => look == '2003';

/// The install window of Quake 3 (four clients, many add-ons) in a window of [h] logical px, hosted as in its own window.
Future<InstallPlan> _open(WidgetTester t, String look, double h, {bool hosted = true}) async {
  t.view.physicalSize = Size(700, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  Widget inner = Builder(
    builder: (c) {
      ctx = c;
      return const SizedBox.expand();
    },
  );
  if (hosted) {
    inner = DialogHost(sizes: <Size>[], child: inner);
  }
  await t.pumpWidget(host(_colours(look), Size(700, h), inner));
  await t.pump();
  final lib = library();
  final plan = InstallPlan(lib.catalog.byKey('quake3')!, lib.clientsOf('quake3'));
  unawaited(showOfficialInstall(ctx, plan, target: r'C:\Games\Quake3', free: (_) => '9 GB free'));
  await t.pumpAndSettle();
  return plan;
}

/// The key of the row [r] as the look gives it.
Key _rowKey(String look, InstallRow r) => ValueKey<String>(_old(look) ? 'official:row:${r.text}' : 'official:${r.kind}:${r.text}');

/// The last row a key can reach.
InstallRow _lastRow(InstallPlan plan) => plan.rows().lastWhere((r) => (r.kind == 'extra' && r.enabled) || r.kind == 'client' || r.kind == 'web');

Finder get _list => find.byKey(const ValueKey<String>('official:options'));

bool _inside(WidgetTester t, Finder f, Rect box) {
  final c = t.getRect(f.first).center.dy;
  return c >= box.top && c <= box.bottom;
}

void main() {
  for (final look in _looks) {
    testWidgets('08 GD5a $look: the window is never taller than the screen less 120 px, and not below its least height', (t) async {
      debugScreenHeight = 560;
      addTearDown(() => debugScreenHeight = null);
      final lib = library();
      final plan = InstallPlan(lib.catalog.byKey('quake3')!, lib.clientsOf('quake3'));
      expect(officialHeight(plan), greaterThan(560 - 120), reason: 'the plan alone is taller than the cap');
      expect(officialHeightOld(plan), greaterThan(560 - 120));
      await _open(t, look, 1100, hosted: false);
      final h = t.getSize(find.byKey(const ValueKey<String>('dialog:official'))).height;
      expect(h, lessThanOrEqualTo(560 - 120 + 0.5));
      expect(h, greaterThan(350));
      // everything is reached: Install and Cancel inside the window
      expect(t.getRect(find.byKey(const ValueKey<String>('dialog-button:Install'))).bottom, lessThanOrEqualTo(t.getRect(find.byKey(const ValueKey<String>('dialog:official'))).bottom));
    });

    testWidgets('08 GD5a $look: the options list scrolls by the mouse wheel to its last option', (t) async {
      final plan = await _open(t, look, 450);
      final last = _lastRow(plan);
      final box = t.getRect(_list);
      expect(_inside(t, find.byKey(_rowKey(look, last)), box), isFalse, reason: 'the last option starts out of the list');
      final m = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(m.hover(box.center));
      for (var i = 0; i < 12; i++) {
        await t.sendEventToBinding(m.scroll(const Offset(0, 300)));
        await t.pump();
      }
      expect(_inside(t, find.byKey(_rowKey(look, last)), box), isTrue, reason: 'after the wheel the last option is in the list');
    });

    testWidgets('08 GD5a $look: Tab to the last option brings it into the list', (t) async {
      final plan = await _open(t, look, 450);
      final last = _lastRow(plan);
      final box = t.getRect(_list);
      for (var i = 0; i < 80 && !_inside(t, find.byKey(_rowKey(look, last)), box); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
      }
      expect(_inside(t, find.byKey(_rowKey(look, last)), box), isTrue);
    });

    testWidgets('08 GD5a $look: a taller window gives the list the room, the buttons stay at the bottom, the least window keeps 3 rows', (t) async {
      await _open(t, look, 450);
      double listH() => t.getSize(_list).height;
      double gap() => t.getRect(find.byKey(const ValueKey<String>('dialog:official'))).bottom - t.getRect(find.byKey(const ValueKey<String>('dialog-button:Install'))).bottom;
      final h0 = listH(), g0 = gap();
      t.view.physicalSize = const Size(700, 530);
      await t.pumpAndSettle();
      expect(listH(), closeTo(h0 + 80, 1), reason: 'the list takes the 80 px gained');
      expect(gap(), closeTo(g0, 1));
      // the runner never gives less than the least window; below it the list keeps its least height
      t.view.physicalSize = const Size(700, 330);
      await t.pumpAndSettle();
      expect(listH(), closeTo(officialListMin, 1), reason: 'the least list: 3 rows');
    });
  }
}
