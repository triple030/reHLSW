// 05 L2, L32, 13 S34: the filter band, the button row and the navigation bar at widths where not everything fits.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showNote;
import 'package:rehlsw/ui/widgets/controls.dart' show ToggleSwitch;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'library_test.dart' show library;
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
    for (final width in const <double>[660, 1300]) {
      await t.pumpWidget(RehlswHost(key: UniqueKey(), child: SizedBox(width: width, child: FilterBand(model: m, height: 110, mayStack: false))));
      await t.pump();
      await t.pump();
      final first = t.getRect(key('check:Server not full'));
      final reset = t.getRect(key('filter:reset'));
      for (final name in const <String>['Hide unresponsive', 'Hide fake servers', 'No bots']) {
        expect(t.getRect(key('check:$name')).right, lessThanOrEqualTo(reset.left), reason: '$name at $width');
      }
      final second = t.getRect(key('check:Hide unresponsive'));
      expect(second.top, width < 700 ? greaterThan(first.top) : first.top, reason: '$width');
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
    // 660 wide and 110 high: the second column stands under the first and the band scrolls
    await t.pumpWidget(
      RehlswHost(
        // the reading order of the program's window
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: SizedBox(
            width: 660,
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

  testWidgets('button row: Auto-retry and its Cancel in the language of the program stay visible alongside notes', (t) async {
    Lang.use('German', const <String, String>{'Auto-retry': 'Erneut versuchen', 'Cancel': 'Abbrechen'});
    addTearDown(() => Lang.use('English', const <String, String>{}));
    t.view.physicalSize = const Size(2400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net())..note = 'Copied 198.51.100.1:27960';
    var retryAddr = '198.51.100.1:27960';
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 2300,
          child: ButtonRow(
            model: m,
            filtersOn: false,
            onFilters: () {},
            retryingOf: () => retryAddr,
            onCancelRetry: () => retryAddr = '',
          ),
        ),
      ),
    );
    final retryLine = t.widget<Text>(key('retry-status')).textSpan!.toPlainText();
    expect(retryLine, startsWith('Erneut versuchen: 198.51.100.1:27960 '));
    expect(find.descendant(of: key('retry-cancel'), matching: find.text('Abbrechen')), findsOneWidget);
    final countLine = t.widget<Text>(key('count-line')).textSpan!.toPlainText();
    expect(countLine, contains('Copied 198.51.100.1:27960'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('filter band choice boxes open upward above the trigger (Nr. 69)', (t) async {
    t.view.physicalSize = const Size(1200, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    await t.pumpWidget(
      RehlswHost(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: FilterBand(model: m, height: 110, mayStack: false),
        ),
      ),
    );
    await t.pump();
    final box = t.widget<ChoiceBox>(key('filter:latency'));
    expect(box.above, isTrue);
    final trigger = t.getRect(key('filter:latency'));
    await t.tap(key('filter:latency'));
    await t.pumpAndSettle();
    final menu = t.getRect(key('menu-panel'));
    expect(menu.bottom, lessThanOrEqualTo(trigger.top + 1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('showNote displays formatted text while Copy puts copyText on clipboard (Nr. 46)', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(
      RehlswHost(
        child: Center(
          child: Builder(
            builder: (ctx) => GestureDetector(
              key: const ValueKey<String>('open-note'),
              behavior: HitTestBehavior.opaque,
              onTap: () => showNote(ctx, 'Hidden servers', '1.2.3.4:27015  |  10/16  |  Fake', copy: true, copyText: '1.2.3.4:27015\t10/16\tFake'),
              child: const SizedBox(width: 80, height: 40),
            ),
          ),
        ),
      ),
    );
    await t.tap(key('open-note'));
    await t.pumpAndSettle();
    expect(find.text('1.2.3.4:27015  |  10/16  |  Fake'), findsOneWidget);
    await t.tap(key('dialog-button:Copy'));
    await t.pump();
    expect(copied, '1.2.3.4:27015\t10/16\tFake');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ToggleSwitch wraps long labels to 2 lines without overflow (Nr. 65)', (t) async {
    await t.pumpWidget(
      RehlswHost(
        child: Center(
          child: SizedBox(
            width: 190,
            child: ToggleSwitch(
              value: true,
              label: 'Alle Fenster schlie\u00dfen, wenn ein Spiel gestartet wird',
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    final txt = t.widget<Text>(find.text('Alle Fenster schlie\u00dfen, wenn ein Spiel gestartet wird'));
    expect(txt.maxLines, 2);
    expect(txt.softWrap, isTrue);
  });

  testWidgets('filter band at 1020 px: DayZ -> L4D2 -> Rust -> LAN keeps 2 columns and Reset unclipped in English, German, Hungarian, and Latvian', (t) async {
    await faces(t);
    final dayz = catalog.byKey('dayz')!.name;
    final l4d2 = catalog.byKey('left4dead2')!.name;
    final rust = catalog.byKey('rust')!.name;
    final langFs = plat.MemFs();
    for (final lang in const <String>['German', 'Hungarian', 'Latvian']) {
      langFs.write('/ship/lang/$lang.txt', File('../data/lang/$lang.txt').readAsBytesSync());
    }
    final langs = Lang.files(langFs, '/ship', '/user');
    addTearDown(() => Lang.use('English', const <String, String>{}));

    for (final lang in const <String>['English', 'German', 'Hungarian', 'Latvian']) {
      if (lang == 'English') {
        Lang.use('English', const <String, String>{});
      } else {
        await Lang.loadNow(langs, lang);
      }
      for (final density in const <String>['compact', 'default']) {
        final net = FakeNet(
          internet: <String, List<ServerRecord>>{
            dayz: <ServerRecord>[rec('DayZ Official EU', '198.51.100.1', 2302, game: dayz, map: 'chernarusplus')],
            l4d2: <ServerRecord>[
              ServerRecord(
                name: 'Valve Left4Dead 2 Falkenstein Server',
                game: l4d2,
                players: 3,
                max: 4,
                map: 'c2m1_highway',
                pingMs: 28,
                host: '138.199.142.210',
                port: 27015,
                folder: 'left4dead2',
                mode: 'Coop',
                appId: 550,
              ),
            ],
            rust: <ServerRecord>[rec('Rustafied EU', '198.51.100.2', 28015, game: rust, map: 'Procedural Map')],
          },
          lan: <ServerRecord>[rec('LAN Box', '192.168.1.5', 27015, game: l4d2, map: 'c1m1_hotel')],
        );
        final (m, ui, _) = await pumpSkin(t, 'reHLSW', size: const Size(1020, 744), net: net);
        m.settings.set('ui.density', density);
        ui.setSidebarWidth(220);
        ui.setFilters(true);
        ui.setInfo(false);
        await t.pump();
        await t.pump();

        Future<void> verify(String label, List<String> col2Checks) async {
          await t.pump();
          await t.pump();
          final tag = '$lang/$density/$label';
          final band = t.getRect(key('filter-band'));
          final playersBox = t.getRect(key('filter:players'));
          final col1First = t.getRect(key('check:Server not full'));
          final col1Last = t.getRect(key('check:Is not password protected'));
          final reset = t.getRect(key('filter:reset'));
          expect(playersBox.bottom, lessThanOrEqualTo(band.bottom), reason: '$tag Players box clipped vertically');
          expect(col1Last.bottom, lessThanOrEqualTo(band.bottom), reason: '$tag col1 clipped');
          expect(reset.bottom, lessThanOrEqualTo(band.bottom), reason: '$tag Reset clipped vertically');
          expect(reset.right, lessThanOrEqualTo(band.right), reason: '$tag Reset clipped horizontally');
          expect(key('scroll:filters'), findsNothing, reason: '$tag unexpected filter scrollbar');
          expect(t.getRect(key('check:${col2Checks.first}')).top, col1First.top, reason: '$tag col2 wrapped under col1');
          for (final c in col2Checks) {
            final r = t.getRect(key('check:$c'));
            expect(r.left, greaterThan(col1First.left), reason: '$tag $c not in column 2');
            expect(r.right, lessThanOrEqualTo(reset.left), reason: '$tag $c overlaps Reset');
            expect(r.bottom, lessThanOrEqualTo(band.bottom), reason: '$tag $c clipped below band');
          }
        }

        // DayZ -> L4D2 (Official Valve servers) -> Rust -> LAN
        m.chooseGame(dayz);
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await verify('DayZ', const <String>['Hide unresponsive', 'Hide fake servers', 'No bots']);

        m.chooseGame(l4d2);
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await verify('L4D2', const <String>['Hide unresponsive', 'Hide fake servers', 'Official Valve servers']);

        m.chooseGame(rust);
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await verify('Rust', const <String>['Hide unresponsive', 'Hide fake servers', 'No bots']);

        await chooseTab(t, 'reHLSW', ServersTab.lan);
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await verify('LAN', const <String>['Scan only installed games', 'Hide unresponsive', 'No bots']);

        // Reset button stays reachable after switching through L4D2 -> Rust -> LAN
        m.setFilters(name: 'abc');
        await t.pump();
        await t.tap(key('filter:reset'));
        await t.pump();
        expect(m.fName, isEmpty, reason: '$lang/$density Reset tap failed');

        await settle(t);
        await t.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('filter band stacks cleanly below stackBelow so heightFor and layout keep checkboxes and Reset unclipped', (t) async {
    await faces(t);
    final m = model(net: q3Net());
    final metrics = metricsFor(preset: plat.SizePreset.compact, textPx: 0);
    const narrowW = FilterBand.stackBelow - 10;
    final h = FilterBand.heightFor(metrics, narrowW);
    expect(h, FilterBand.baseHeight(metrics) + metrics.px(72));
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: narrowW,
          child: FilterBand(model: m, height: h, mayStack: true),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    final band = t.getRect(key('filter-band'));
    final first = t.getRect(key('check:Server not full'));
    final second = t.getRect(key('check:Hide unresponsive'));
    final reset = t.getRect(key('filter:reset'));
    expect(second.top, first.top);
    expect(second.left, greaterThan(first.left));
    expect(t.getRect(key('check:No bots')).bottom, lessThanOrEqualTo(band.bottom));
    expect(reset.bottom, lessThanOrEqualTo(band.bottom));
    expect(key('scroll:filters'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('bottom Games nav tab tooltip lists games with available updates', (t) async {
    final lib = library(entries: <LibraryEntry>[
      LibraryEntry(id: 'jk2-1')
        ..gameKey = 'jediknight2'
        ..title = 'Jedi Knight 2'
        ..exePath = '/mock/games/jk2/jk2mvmp.exe'
        ..clientName = 'JK2MV (64 bit)',
      LibraryEntry(id: 'et-1')
        ..gameKey = 'et'
        ..title = 'Wolfenstein - Enemy Territory'
        ..exePath = '/mock/games/et/etl.exe'
        ..clientName = 'ET: Legacy',
    ]);
    lib.clientUpdates.found['jk2-1'] = const ClientOffer(
      'github:mvdevs/jk2mv',
      ReleaseAsset(url: 'https://example.org/jk2mv.zip', size: 1, release: '1.4.2', name: 'jk2mv.zip'),
    );
    await pumpSkin(t, 'reHLSW', library: lib, size: const Size(1200, 800));
    await t.pump();

    final gamesNav = key('nav:Games');
    expect(gamesNav, findsOneWidget);
    expect(find.descendant(of: gamesNav, matching: find.text('1 update')), findsOneWidget);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    await mouse.moveTo(t.getCenter(gamesNav));
    await t.pump(const Duration(milliseconds: 550));
    expect(find.text('1 update: Jedi Knight 2 (JK2MV)'), findsOneWidget);

    await mouse.moveTo(Offset.zero);
    await t.pump();

    lib.clientUpdates.found['et-1'] = const ClientOffer(
      'github:etlegacy/etlegacy',
      ReleaseAsset(url: 'https://example.org/et.zip', size: 1, release: '2.83.1', name: 'et.zip'),
    );
    lib.touched();
    await t.pump();
    expect(find.descendant(of: gamesNav, matching: find.text('2 updates')), findsOneWidget);

    await mouse.moveTo(t.getCenter(gamesNav));
    await t.pump(const Duration(milliseconds: 550));
    expect(
      find.text('2 updates:\nJedi Knight 2 (JK2MV)\nWolfenstein - Enemy Territory (ET: Legacy)'),
      findsOneWidget,
    );

    await mouse.moveTo(Offset.zero);
    await t.pump();
    await settle(t);
    await t.pumpWidget(const SizedBox());
  });
}
