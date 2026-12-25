// 05 L25, L34, L35, 13 S97 to S99: in every skin, at the smallest, the usual and a large size and with each bar open, every
// control of the Servers window can be seen and clicked; none covers another.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show frameMinSize, shadowMargins;

import 'skins_support.dart';

/// The controls a user clicks: buttons, check boxes, filter fields, tabs.
List<Element> controls(WidgetTester t) => <Element>[
  ...find
      .byWidgetPredicate((w) {
        final k = w.key;
        if (w is SkinButton) {
          return true;
        }
        if (k is! ValueKey<String>) {
          return false;
        }
        final v = k.value;
        return v.startsWith('check:') || v.startsWith('filter:') || v.startsWith('classic-tab:') || v.startsWith('tab:') || v == 'fake-link';
      })
      .evaluate(),
];

String nameOf(Element e) {
  final w = e.widget;
  if (w is SkinButton) {
    return 'button ${w.label ?? w.key}';
  }
  return '${w.key}';
}

/// Problems at this size and state: a control out of the window, covered, or overlapping another.
List<String> problems(WidgetTester t, Size view) {
  final win = Rect.fromLTRB(shadowMargins.left, shadowMargins.top, view.width - shadowMargins.right, view.height - shadowMargins.bottom);
  final out = <String>[];
  final boxes = <(String, Rect)>[];
  for (final e in controls(t)) {
    final ro = e.renderObject;
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) {
      continue;
    }
    final r = ro.localToGlobal(Offset.zero) & ro.size;
    final n = nameOf(e);
    // a link inside a line cut with "..." is not laid out: not shown
    if (r.width.isNaN || r.width < 1 || r.height < 1) {
      continue;
    }
    if (!win.inflate(0.5).contains(r.topLeft) || !win.inflate(0.5).contains(r.bottomRight)) {
      out.add('$n out of the window $r');
      continue;
    }
    final hit = t.hitTestOnBinding(r.center);
    if (!hit.path.any((h) => identical(h.target, ro) || (h.target is RenderObject && _below(h.target as RenderObject, ro)))) {
      out.add('$n covered at ${r.center}');
    }
    boxes.add((n, r));
  }
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      final a = boxes[i].$2, b = boxes[j].$2;
      final x = a.intersect(b);
      if (x.width > 0.5 && x.height > 0.5 && !_nested(a, b)) {
        out.add('${boxes[i].$1} overlaps ${boxes[j].$1}');
      }
    }
  }
  return out;
}

/// [inner] lies inside [outer] (a field inside its combo box key).
bool _nested(Rect a, Rect b) => (a.contains(b.topLeft) && a.contains(b.bottomRight - const Offset(0.1, 0.1))) || (b.contains(a.topLeft) && b.contains(a.bottomRight - const Offset(0.1, 0.1)));

bool _below(RenderObject hit, RenderObject target) {
  RenderObject? p = hit;
  while (p != null) {
    if (identical(p, target)) {
      return true;
    }
    p = p.parent;
  }
  return false;
}

/// The smallest Servers window of [skin], as main.dart gives it.
Size smallest(String skin) => frameMinSize(const Size(1000, 600), const Size(1080, 600), skin == 'reHLSW' ? null : classicSkinThemes['$skin Original']);

void main() {
  test('13 S97k: the Servers window of an Original theme is at least 1080 wide, reHLSW 1000', () {
    expect(smallest('reHLSW'), const Size(1000, 600));
    for (final s in const <String>['2003']) {
      expect(smallest(s), const Size(1080, 600), reason: s);
    }
  });

  final sizes = <String, Size>{
    'smallest': Size.zero,
    'usual': const Size(1120 + 80, 716 + 84),
    'large': const Size(1700 + 80, 1050 + 84),
  };
  final states = <String, void Function(UiSettings ui)>{
    'filters': (ui) => ui
      ..setFilters(true)
      ..setRcon(false),
    'no bar': (ui) => ui
      ..setFilters(false)
      ..setRcon(false),
    'rcon': (ui) => ui
      ..setFilters(false)
      ..setRcon(true),
    'every band': (ui) => ui
      ..setFilters(true)
      ..setRcon(true)
      ..setInfo(true),
  };
  for (final skin in everySkin) {
    for (final s in sizes.entries) {
      for (final st in states.entries) {
        final view = s.key == 'smallest' ? Size(smallest(skin).width + 80, smallest(skin).height + 84) : s.value;
        testWidgets('$skin, ${s.key}, ${st.key}: every control seen, reachable, alone', (t) async {
          await pumpSkin(t, skin, size: view, setUp: st.value);
          await t.pump();
          expect(problems(t, view), isEmpty);
          await settle(t);
        });
      }
    }
  }
}
