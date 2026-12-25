// 05 L2, L32, 13 S34: the filter band, the button row and the navigation bar at widths where not everything fits.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';

import 'model_test.dart' show q3Net;
import 'skins_support.dart' show chooseTab, faces, pumpSkin, settle;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('filter band: the second column of check boxes goes under the first where both do not fit', (t) async {
    t.view.physicalSize = const Size(1400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    for (final width in const <double>[770, 1300]) {
      await t.pumpWidget(RehlswHost(key: UniqueKey(), child: SizedBox(width: width, child: FilterBand(model: m, height: 110, mayStack: false))));
      await t.pump();
      await t.pump();
      final first = t.getRect(key('check:Server not full'));
      final reset = t.getRect(key('filter:reset'));
      for (final name in const <String>['Hide unresponsive', 'Hide fake servers', 'No bots']) {
        expect(t.getRect(key('check:$name')).right, lessThanOrEqualTo(reset.left), reason: '$name at $width');
      }
      final second = t.getRect(key('check:Hide unresponsive'));
      expect(second.top, width < 800 ? greaterThan(first.top) : first.top, reason: '$width');
    }
  });

  testWidgets('filter band at the 1200 px window: on every tab both columns of check boxes and Reset are in sight', (t) async {
    final (m, ui, _) = await pumpSkin(t, 'reHLSW', size: const Size(1200, 800));
    ui.setFilters(true);
    for (final tab in ServersTab.values) {
      await chooseTab(t, 'reHLSW', tab);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(m.tab, tab);
      final band = t.getRect(key('filter-band'));
      final first = t.getRect(key('check:Server not full'));
      final names = <String>[
        if (tab != ServersTab.internet) 'Scan only installed games',
        'Hide unresponsive',
        if (tab == ServersTab.internet) 'Hide fake servers',
        'No bots',
      ];
      // the second column stands beside the first, not under it
      expect(t.getRect(key('check:${names.first}')).top, first.top, reason: '$tab');
      final reset = t.getRect(key('filter:reset'));
      for (final name in names) {
        final r = t.getRect(key('check:$name'));
        expect(r.left, greaterThan(first.left), reason: '$tab $name');
        expect(r.right, lessThanOrEqualTo(reset.left), reason: '$tab $name');
        expect(r.bottom, lessThanOrEqualTo(band.bottom), reason: '$tab $name');
      }
      expect(reset.bottom, lessThanOrEqualTo(band.bottom), reason: '$tab: Reset lies under the band');
      expect(reset.right, lessThanOrEqualTo(band.right), reason: '$tab');
      // a click reaches it
      m.setFilters(name: 'abc');
      await t.pump();
      await t.tap(key('filter:reset'));
      await t.pump();
      expect(m.fName, isEmpty, reason: '$tab: Reset was not hit');
    }
    await settle(t);
  });

  testWidgets('filter band: Tab walks every box of a band that scrolls before it goes on to what lies below', (t) async {
    t.view.physicalSize = const Size(1400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    final name = FocusNode(debugLabel: 'name');
    final below = FocusNode(debugLabel: 'below');
    addTearDown(name.dispose);
    addTearDown(below.dispose);
    // 770 wide and 110 high: the second column stands under the first and the band scrolls
    await t.pumpWidget(
      RehlswHost(
        // the reading order of the program's window
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: SizedBox(
            width: 770,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                FilterBand(model: m, height: 110, mayStack: false, nameFocus: name),
                // a control right under the band, at the left: reading order alone takes it before a hidden box
                Align(
                  alignment: Alignment.centerLeft,
                  child: Focus(focusNode: below, child: const SizedBox(width: 120, height: 22)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pump();
    name.requestFocus();
    await t.pump();
    expect(FocusManager.instance.primaryFocus, name);
    final band = t.getRect(key('filter-band'));
    expect(t.getRect(key('check:No bots')).top, greaterThanOrEqualTo(band.bottom), reason: 'the last box starts out of sight');
    String? boxOf(FocusNode? f) {
      String? hit;
      f?.context?.visitAncestorElements((e) {
        final k = e.widget.key;
        if (k is ValueKey<String> && k.value.startsWith('check:')) {
          hit = k.value;
          return false;
        }
        return true;
      });
      return hit;
    }

    final walk = <String>[];
    // the step Tab makes (the host of this test has no key map)
    for (var i = 0; i < 60 && FocusManager.instance.primaryFocus != below; i++) {
      FocusManager.instance.primaryFocus!.nextFocus();
      await t.pump();
      final b = boxOf(FocusManager.instance.primaryFocus);
      if (b != null && (walk.isEmpty || walk.last != b)) {
        walk.add(b);
      }
    }
    expect(FocusManager.instance.primaryFocus, below, reason: 'Tab leaves the band: $walk');
    expect(walk, <String>[
      'check:Server not full',
      'check:Has users playing',
      'check:Is not password protected',
      'check:Hide unresponsive',
      'check:Hide fake servers',
      'check:No bots',
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('navigation bar: the traffic meter shows only where it ends before the items; long words widen it', (t) async {
    await faces(t);
    t.view.physicalSize = const Size(1400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(() => Lang.use('English', const <String, String>{}));
    final meter = TrafficMeter(null);
    addTearDown(meter.dispose);
    Future<void> pump(double width) => t.pumpWidget(
      RehlswHost(
        key: UniqueKey(),
        child: SizedBox(width: width, child: NavBar(selected: 1, onSelect: (_) {}, serversSub: '', traffic: meter)),
      ),
    );
    await pump(500);
    expect(key('traffic'), findsNothing);
    await pump(1200);
    final short = t.getRect(key('traffic'));
    expect(short.left, greaterThan(t.getRect(key('nav:Settings')).right));
    Lang.use('Long', const <String, String>{'In': 'Eingehend', 'Out': 'Ausgehend'});
    await pump(1200);
    expect(t.getRect(key('traffic')).width, greaterThan(short.width));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('button row: Auto-retry and its Cancel in the language of the program', (t) async {
    Lang.use('German', const <String, String>{'Auto-retry': 'Erneut versuchen', 'Cancel': 'Abbrechen'});
    addTearDown(() => Lang.use('English', const <String, String>{}));
    t.view.physicalSize = const Size(2400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 2300,
          child: ButtonRow(model: model(net: q3Net()), filtersOn: false, onFilters: () {}, retrying: '198.51.100.1:27960', onCancelRetry: () {}),
        ),
      ),
    );
    final line = t.widget<Text>(key('count-line')).textSpan!.toPlainText();
    expect(line, startsWith('Erneut versuchen: 198.51.100.1:27960 '));
    expect(find.descendant(of: key('retry-cancel'), matching: find.text('Abbrechen')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
