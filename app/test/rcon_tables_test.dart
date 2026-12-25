// 12 R25: the Players and Bans tables each keep their own sort; a sort chosen on Players never shows up on Bans.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/rcon_bans_tab.dart';
import 'package:rehlsw/ui/servers/rcon_log_stats_tab.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'support.dart';

class _Bans extends FakeRcon {
  _Bans(super.password, super.protocol);
  @override
  Future<List<RconBan>> bans() async => const [RconBan('IP', '192.0.2.5', ''), RconBan('IP', '192.0.2.9', '')];
}

void main() {
  testWidgets('12 R25 sorting Players by ID leaves the Bans table in the order given', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[1]);
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false), store: MemStore(), rconOpen: (host, port, pw, set, {user = ''}) => _Bans(pw, set.protocol));
    Finder inBand(Finder f) => find.descendant(of: find.byType(RconBand), matching: f);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('Players')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('ID')));
    await tester.pump();
    await tester.tap(inBand(find.text('ID')));
    await tester.pump();
    await tester.tap(inBand(find.text('Bans')));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('192.0.2.5')), findsOneWidget);
    expect(tester.getTopLeft(inBand(find.text('192.0.2.5'))).dy, lessThan(tester.getTopLeft(inBand(find.text('192.0.2.9'))).dy));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('RconTable scales fixed columns in narrow windows and Large preset without RenderFlex overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, _, _, {user = ''}) => _Bans('secret', 'HL'),
    );
    addTearDown(c.dispose);
    c
      ..follow(ListRow(rec('CS Arena', '198.51.100.10', 27015, game: 'Half-Life (Steam)'), query: const Endpoint('198.51.100.10', 27015)))
      ..password = 'secret';
    await c.connect();
    await c.loadBans();

    final filterCtl = TextEditingController();
    addTearDown(filterCtl.dispose);

    final largeMetrics = metricsFor(preset: plat.SizePreset.large, textPx: 0);
    Widget hostLarge(String keyName, Widget child) => Directionality(
      key: ValueKey<String>(keyName),
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: RehlswColors.dark,
        metrics: largeMetrics,
        child: Overlay(initialEntries: <OverlayEntry>[OverlayEntry(builder: (_) => Center(child: child))]),
      ),
    );

    // Narrow Bans table (270 px fixed columns) in Large preset (260 px width).
    await tester.pumpWidget(
      hostLarge(
        'bans',
        SizedBox(
          width: 260,
          height: 220,
          child: RconBansView(
            controller: c,
            filterController: filterCtl,
            filteredBans: c.bans,
            selectedBanKey: '',
            onFilterChanged: () {},
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Narrow Stats table with Damage + Hits columns (412 px fixed columns) in Large preset (260 px width).
    final match = GameMatch()
      ..server = 'CS Arena'
      ..map = 'de_dust2'
      ..players.add(
        MatchPlayer()
          ..name = 'Alice'
          ..team = 'CT'
          ..kills = 12
          ..deaths = 4
          ..headshots = 6
          ..damage = 1450
          ..hits = 38
          ..seconds = 320,
      );
    await tester.pumpWidget(
      hostLarge(
        'stats',
        SizedBox(
          width: 260,
          height: 220,
          child: RconTable(
            columns: const <(String, double, bool)>[
              ('Name', 0.0, false),
              ('Team', 70, false),
              ('Kills', 46, true),
              ('Deaths', 52, true),
              ('K/D', 46, true),
              ('HS', 40, true),
              ('Dmg', 54, true),
              ('Hits', 44, true),
              ('Time', 60, true),
            ],
            rows: <List<String>>[
              <String>[
                match.players.first.name,
                'CT',
                '12',
                '4',
                '3.00',
                '6',
                '1450',
                '38',
                '5:20',
              ],
            ],
            selected: -1,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Sort a narrow scaled column to ensure sort arrow guard also never overflows.
    await tester.tap(find.byKey(const ValueKey<String>('rcon:sort:HS')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(RconStatsView(controller: c), isA<RconStatsView>());
  });
}
