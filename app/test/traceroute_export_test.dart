import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/geo_service.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/theme/tracker_scheme.dart' show TrackerBorderStyle, TrackerScheme;
import 'package:rehlsw/ui/servers/export_dialog.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/traceroute_dialog.dart';
import 'package:rehlsw/ui/widgets/field.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

class _FakeTraceProber implements TraceProber {
  _FakeTraceProber({this.changeRouteOnRound = 0, this.failResolve = false, this.hopCount = 3});

  final int changeRouteOnRound;
  final bool failResolve;
  final int hopCount;
  int _probeRound = 0;

  @override
  bool get supportsPerHopRouteCheck => true;

  @override
  Future<String?> resolveHost(String host) async => failResolve ? null : '198.51.100.50';

  @override
  Future<List<TraceProbeResult>> discoverRoute(String targetIp, {required int maxHops, required int timeoutMs}) async {
    if (hopCount != 3) {
      return <TraceProbeResult>[
        for (var i = 1; i <= hopCount; i++)
          TraceProbeResult(
            ttl: i,
            ip: i == hopCount ? '198.51.100.50' : '198.51.100.$i',
            rttMs: i * 2,
            reachedTarget: i == hopCount,
          ),
      ];
    }
    return const <TraceProbeResult>[
      TraceProbeResult(ttl: 1, ip: '192.168.1.1', rttMs: 2),
      TraceProbeResult(ttl: 2, ip: '198.51.100.1', rttMs: 14),
      TraceProbeResult(ttl: 3, ip: '198.51.100.50', rttMs: 28, reachedTarget: true),
    ];
  }

  @override
  Future<TraceProbeResult> probeHop(String targetIp, int ttl, String? expectedHopIp, {required int timeoutMs}) async {
    if (ttl == 1) {
      _probeRound++;
    }
    if (ttl == 2 && changeRouteOnRound > 0 && _probeRound >= changeRouteOnRound) {
      return const TraceProbeResult(ttl: 2, ip: '203.0.113.99', rttMs: 36);
    }
    if (ttl == 2) {
      // Simulate one timeout sample to exercise loss & red bar rendering.
      return const TraceProbeResult(ttl: 2);
    }
    return TraceProbeResult(
      ttl: ttl,
      ip: expectedHopIp,
      rttMs: ttl == 1 ? 2 : 30,
      reachedTarget: ttl == 3,
    );
  }
}

class _SlowCloseTraceSession extends TracerouteSession {
  _SlowCloseTraceSession(super.host, {this.closeGate})
      : super(
          pingInterval: const Duration(hours: 1),
          prober: _FakeTraceProber(),
          reverseDns: (_) async => null,
        );

  final Completer<void>? closeGate;
  bool closed = false;

  @override
  Future<void> close() async {
    if (closeGate != null && !closeGate!.isCompleted) {
      await closeGate!.future;
    }
    closed = true;
    await super.close();
  }
}

void main() {
  group('Native Traceroute dialog', () {
    testWidgets('displays hop table, GeoIP country code, reverse DNS, 120-sample graph, and route-change warning', (t) async {
      final db = OfflineGeoIp.fromBytes(OfflineGeoIp.encodeCsv('198.51.100.0,198.51.100.255,DE\n203.0.113.0,203.0.113.255,US\n'));
      final geo = GeoService.forTest(db: db);
      late TracerouteSession session;

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 800,
            height: 560,
            child: TraceroutePanel(
              initialHost: '198.51.100.50',
              geo: geo,
              sessionFactory: (host) {
                session = TracerouteSession(
                  host,
                  pingInterval: const Duration(hours: 1),
                  prober: _FakeTraceProber(changeRouteOnRound: 1),
                  reverseDns: (ip) async => ip == '198.51.100.50' ? 'frankfurt.example.net' : null,
                );
                return session;
              },
            ),
          ),
        ),
      );

      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();

      expect(find.byKey(const ValueKey<String>('trace:hop:1')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('trace:hop:2')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('trace:hop:3')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('trace:graph')), findsOneWidget);
      expect(find.text('DE'), findsAtLeastNWidgets(1));
      expect(find.text('frankfurt.example.net'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('trace:route-changed')), findsNothing);

      // Trigger one ping round where hop 2 changes router IP -> routeChanged banner appears.
      await t.runAsync(() => session.pingOnce());
      await t.pump();

      expect(find.byKey(const ValueKey<String>('trace:route-changed')), findsOneWidget);
      expect(find.text('Different Route detected'), findsAtLeastNWidgets(1));

      final report = formatTraceReport(session.snapshot, geo: geo);
      expect(report, contains('Traceroute to 198.51.100.50'));
      expect(report, contains('[Different Route detected]'));
      expect(report, contains('203.0.113.99'));
      expect(report, contains('US'));

      // Stop button immediately gives UI feedback (Stop -> Start) and closes session cleanly.
      expect(find.text('Stop'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('trace:toggle')));
      await t.pump();
      expect(find.text('Start'), findsOneWidget);
      expect(find.textContaining('Stopped'), findsOneWidget);
    });

    testWidgets('resets Stop button back to Start when host resolution fails', (t) async {
      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 800,
            height: 560,
            child: TraceroutePanel(
              initialHost: 'nonexistent.invalid',
              sessionFactory: (host) => TracerouteSession(
                host,
                pingInterval: const Duration(hours: 1),
                prober: _FakeTraceProber(failResolve: true),
              ),
            ),
          ),
        ),
      );
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('Could not resolve nonexistent.invalid.'), findsAtLeastNWidgets(1));
    });

    testWidgets('narrow width + Large text preset never overflows, aligns Loss % beside scrollbar, and autofocuses empty host', (t) async {
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            metrics: RehlswMetrics.design.derive(rows: 1.15, space: 1.15, text: 1.5, step: 2),
            listExtra: 1.5,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: 420,
                      height: 460,
                      child: TraceroutePanel(
                        initialHost: '',
                        sessionFactory: (host) => TracerouteSession(
                          host,
                          pingInterval: const Duration(hours: 1),
                          prober: _FakeTraceProber(hopCount: 16),
                          reverseDns: (_) async => null,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(t.widget<SkinField>(find.byKey(const ValueKey<String>('trace:host'))).autofocus, isTrue);

      await t.enterText(find.byKey(const ValueKey<String>('trace:host')), '198.51.100.50');
      await t.tap(find.byKey(const ValueKey<String>('trace:toggle')));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);

      final hop1 = find.byKey(const ValueKey<String>('trace:hop:1'));
      expect(hop1, findsOneWidget);
      final headerLoss = t.getRect(find.text('Loss %').first);
      final rowLoss = t.getRect(find.descendant(of: hop1, matching: find.text('0.0%')).first);
      expect(headerLoss.right, closeTo(rowLoss.right, 1.5));
    });

    testWidgets('overlapping start calls do not leak an active TracerouteSession', (t) async {
      final firstCloseGate = Completer<void>();
      final sessions = <_SlowCloseTraceSession>[];

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 800,
            height: 560,
            child: TraceroutePanel(
              initialHost: '198.51.100.50',
              sessionFactory: (host) {
                final s = _SlowCloseTraceSession(
                  host,
                  closeGate: sessions.isEmpty ? firstCloseGate : null,
                );
                sessions.add(s);
                return s;
              },
            ),
          ),
        ),
      );
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      expect(sessions, hasLength(1));

      // Submit host twice while first session close is still pending.
      final field = find.byKey(const ValueKey<String>('trace:host'));
      await t.tap(field);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();

      firstCloseGate.complete();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();

      // Only one replacement session should be created, not two overlapping ones.
      expect(sessions, hasLength(2));
      expect(sessions[0].closed, isTrue);
      expect(sessions[1].closed, isFalse);

      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect(sessions[1].closed, isTrue);
    });

    testWidgets('showTracerouteDialog matches skin border decoration and guards close after host unmount', (t) async {
      // 1. Sharp-corner skins: 2003 Original, 3D Bevel, and 1px Wireframe.
      final bevelScheme = TrackerScheme.fromRehlswColors(RehlswColors.dark, name: 'TestBevel', borderStyle: TrackerBorderStyle.bevel3d)
          .compileToRehlswColors(composited: false, isRetro: false);
      final wireScheme = TrackerScheme.fromRehlswColors(RehlswColors.dark, name: 'TestWire', borderStyle: TrackerBorderStyle.wireframe1px)
          .compileToRehlswColors(composited: false, isRetro: false);
      for (final colors in <RehlswColors>[classicSkinThemes['2003 Original']!, bevelScheme, wireScheme]) {
        await t.pumpWidget(
          RehlswHost(
            colors: colors,
            child: Builder(
              builder: (ctx) => GestureDetector(
                key: const ValueKey<String>('open-trace'),
                onTap: () => unawaited(showTracerouteDialog(ctx)),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await t.tap(find.byKey(const ValueKey<String>('open-trace')));
        await t.pump();
        final box = t.widget<Container>(find.byKey(const ValueKey<String>('dialog:traceroute')));
        final dec = box.decoration! as BoxDecoration;
        expect(dec.borderRadius, isNull);
        expect(box.clipBehavior, Clip.hardEdge);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
      }

      // 2. Modern dark subtle skin: rounded corners and anti-aliased clip.
      await t.pumpWidget(
        RehlswHost(
          colors: RehlswColors.dark,
          child: Builder(
            builder: (ctx) => GestureDetector(
              key: const ValueKey<String>('open-trace'),
              onTap: () => unawaited(showTracerouteDialog(ctx)),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey<String>('open-trace')));
      await t.pump();
      final box = t.widget<Container>(find.byKey(const ValueKey<String>('dialog:traceroute')));
      final dec = box.decoration! as BoxDecoration;
      expect(dec.borderRadius, isNotNull);
      expect(box.clipBehavior, Clip.antiAlias);

      // Triggering close after the Overlay host is unmounted must not throw.
      final panel = t.widget<TraceroutePanel>(find.byType(TraceroutePanel));
      await t.pumpWidget(const SizedBox());
      expect(() => panel.onClose?.call(), returnsNormally);
    });
  });

  group('Customizable Export dialog', () {
    test('excludes RCON password and join password by default across txt, csv, and json', () {
      const rows = <ExportRowData>[
        ExportRowData(
          address: '198.51.100.10:27015',
          name: 'Alpha, "Pro" Server',
          game: 'Half-Life (Steam)',
          country: 'Germany',
          location: 'EU Central',
          password: 'join-secret',
          rconPassword: 'rcon-super-secret',
        ),
      ];

      const def = ExportOptions();
      expect(def.includeRconPassword, isFalse);
      expect(def.includePassword, isFalse);

      // Plain text default omits secrets.
      final txt = formatCustomExport(rows: rows, options: def);
      expect(txt, contains('198.51.100.10:27015'));
      expect(txt, contains('Germany (EU Central)'));
      expect(txt, isNot(contains('join-secret')));
      expect(txt, isNot(contains('rcon-super-secret')));

      // CSV escapes commas and quotes properly, neutralizes formula injection, and omits secrets by default.
      final csv = formatCustomExport(rows: rows, options: def.copyWith(format: ExportFormat.csv));
      expect(csv, contains('"Alpha, ""Pro"" Server"'));
      expect(csv, isNot(contains('RCON Password')));
      expect(csv, isNot(contains('rcon-super-secret')));

      final formulaCsv = formatCustomExport(
        rows: const <ExportRowData>[
          ExportRowData(
            address: '198.51.100.10:27015',
            name: '=HYPERLINK("http://evil.invalid","Click")',
            game: '+cmd|calc',
          ),
        ],
        options: def.copyWith(format: ExportFormat.csv),
      );
      expect(formulaCsv, contains("'=HYPERLINK("));
      expect(formulaCsv, contains("'+cmd|calc"));

      // JSON includes RCON password ONLY when explicitly opted in.
      final jsonDefault = jsonDecode(formatCustomExport(rows: rows, options: def.copyWith(format: ExportFormat.json))) as List<dynamic>;
      final firstDefault = jsonDefault.first as Map<String, dynamic>;
      expect(firstDefault.containsKey('rconPassword'), isFalse);
      expect(firstDefault.containsKey('password'), isFalse);

      final jsonWithRcon = jsonDecode(
        formatCustomExport(
          rows: rows,
          options: def.copyWith(format: ExportFormat.json, includeRconPassword: true),
        ),
      ) as List<dynamic>;
      final firstWithRcon = jsonWithRcon.first as Map<String, dynamic>;
      expect(firstWithRcon['rconPassword'], 'rcon-super-secret');
    });

    testWidgets('Export dialog keeps RCON password unchecked by default and shows warning when enabled', (t) async {
      final s1 = rec('Berlin Match', '198.51.100.10', 27015, game: 'Half-Life (Steam)');
      final m = model(
        net: FakeNet(internet: <String, List<ServerRecord>>{'Half-Life (Steam)': <ServerRecord>[s1]}),
      );
      m
        ..setTab(ServersTab.internet)
        ..chooseGame('Half-Life (Steam)');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));

      final store = MemStore()..write(rconStoreName('198.51.100.10', 27015), 'secret-rcon');

      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (ctx) => GestureDetector(
              key: const ValueKey<String>('open-export'),
              onTap: () => showExportDialog(ctx, model: m, listName: 'Favorites', store: store),
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await t.tap(find.byKey(const ValueKey<String>('open-export')));
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('export:field:rconPassword')), findsOneWidget);
      expect(find.text('RCON passwords are excluded by default for security.'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('export:field:rconPassword')));
      await t.pumpAndSettle();
      expect(find.text('Warning: exported output will contain plaintext RCON passwords.'), findsOneWidget);
    });
  });

  group('Unified reHLSW keyboard shortcuts', () {
    testWidgets('Ctrl+T opens Traceroute, Ctrl+M enables Minimize (no traffic), Ctrl+R toggles RCON', (t) async {
      final m = model(
        net: FakeNet(
          internet: <String, List<ServerRecord>>{
            'Quake 3 Arena': <ServerRecord>[rec('Arena 1', '198.51.100.50', 27960)],
          },
        ),
      );
      final ui = UiSettings(m.settings);
      await pumpApp(t, m, ui: ui, store: MemStore());

      // Ctrl+R toggles RCON band.
      expect(ui.rcon, isFalse);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyR);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(ui.rcon, isTrue);

      // Ctrl+M pauses traffic via Minimize (no traffic).
      expect(m.minimizedNoTraffic, isFalse);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(m.minimizedNoTraffic, isTrue);
      expect(m.isTrafficPaused, isTrue);

      // Ctrl+T opens native Traceroute dialog.
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyT);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:traceroute')), findsOneWidget);

      // Escape closes Traceroute dialog cleanly.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:traceroute')), findsNothing);
    });

    testWidgets('Ctrl+Shift+F and F3 open and focus RCON console search when RCON is open; Admin @ alert updates status bar; ui.font updates live', (t) async {
      final m = model(
        net: FakeNet(
          internet: <String, List<ServerRecord>>{
            'Half-Life (Steam)': <ServerRecord>[rec('Arena 1', '198.51.100.50', 27015, game: 'Half-Life (Steam)')],
          },
        ),
      );
      m
        ..setTab(ServersTab.internet)
        ..chooseGame('Half-Life (Steam)');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));

      final ui = UiSettings(m.settings)..setRcon(true);
      await pumpApp(t, m, ui: ui, store: MemStore());
      await t.pump();

      // Switch to Maps tab first, then press Ctrl+Shift+F -> switches to Console and opens search bar.
      await t.tap(find.byKey(const ValueKey<String>('rcon-tab:Maps')));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsNothing);

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsOneWidget);

      // Close search bar, then press F3 -> re-opens RCON console search bar.
      await t.tap(find.byKey(const ValueKey<String>('rcon:search-close')));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsNothing);

      await t.sendKeyEvent(LogicalKeyboardKey.f3);
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsOneWidget);

      // Admin @ alert updates status bar note without sound playback.
      final rconCtl = t.widget<RconBand>(find.byType(RconBand)).controller;
      rconCtl.onAdminAlert?.call(
        const RconChatMessage(
          timestamp: '15:00:00',
          sender: 'Bob',
          steamId: 'STEAM_0:0:42',
          team: 'CT',
          text: '@admin cheater',
          isTeamChat: true,
          isAdminAlert: true,
        ),
      );
      await t.pump();
      expect(m.note, 'Admin alert from Bob: @admin cheater');

      // Live ui.font change propagates through RehlswTheme.
      ui.setFontFamily('Segoe UI');
      await t.pump();
      final bodyFont = RehlswTheme.textOf(t.element(find.byType(RconBand))).body.fontFamily;
      expect(bodyFont, 'Segoe UI');
    });

    testWidgets('Retro skin Ctrl+D inside IP/Port text field never deletes selected server', (t) async {
      final m = model();
      m.setTab(ServersTab.lists);
      m.paste('198.51.100.10:27960');
      m.select(m.view.first);
      final ui = UiSettings(m.settings)..setSkin('reHLSW Retro');
      await pumpApp(t, m, ui: ui, store: MemStore());
      await t.pump();

      expect(m.view.length, 1);
      // Focus the Retro IP/Port text field and send Ctrl+D -> must NOT delete the server!
      await t.tap(find.byKey(const ValueKey<String>('win-address')));
      await t.pump();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyD);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(m.view.length, 1, reason: 'Ctrl+D while editing text must never delete servers');
    });

    testWidgets('2003 skin F3 and Ctrl+Shift+F search RCON console instead of closing RCON band', (t) async {
      final m = model(
        net: FakeNet(
          internet: <String, List<ServerRecord>>{
            'Half-Life (Steam)': <ServerRecord>[rec('Arena 1', '198.51.100.50', 27015, game: 'Half-Life (Steam)')],
          },
        ),
      );
      m
        ..setTab(ServersTab.internet)
        ..chooseGame('Half-Life (Steam)');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)
        ..setSkin('2003 Original')
        ..setRcon(true);
      await pumpApp(t, m, ui: ui, store: MemStore());
      await t.pump();
      expect(ui.rcon, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.f3);
      await t.pump();
      await t.pump();
      expect(ui.rcon, isTrue, reason: 'F3 must not close the RCON band in 2003 skin');
      expect(find.byKey(const ValueKey<String>('rcon:console-search')), findsOneWidget);
    });

    testWidgets('Retro skin Delete current list asks for confirmation before deleting', (t) async {
      final m = model();
      expect(m.createList('Extra'), isTrue);
      m
        ..useList('Extra')
        ..setTab(ServersTab.lists);
      final ui = UiSettings(m.settings)..setSkin('reHLSW Retro');
      await pumpApp(t, m, ui: ui, store: MemStore());
      await t.pump();

      await t.tap(find.text('Server list'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('win-entry:delete-list')));
      await t.pumpAndSettle();

      // Confirmation dialog appears and list is not deleted yet.
      expect(find.text('Delete the list "Extra" and all its servers?'), findsOneWidget);
      expect(m.lists.names, contains('Extra'));

      // Cancel keeps the list.
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pumpAndSettle();
      expect(m.lists.names, contains('Extra'));

      // Re-open and confirm deletes the list.
      await t.tap(find.text('Server list'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('win-entry:delete-list')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
      await t.pumpAndSettle();
      expect(m.lists.names, isNot(contains('Extra')));
    });
  });
}
