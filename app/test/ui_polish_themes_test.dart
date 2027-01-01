// UI polish, 2003/German/Light/Dark themes, column widths, graphs, Server info latency unit, and Web parity tests.
import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show TrayPicture;
import 'package:rehlsw/ui/servers/lists_parts.dart' show showIgnoredServers;
import 'package:rehlsw/ui/servers/mobile_filter_sheet.dart';
import 'package:rehlsw/ui/servers/mobile_servers_shell.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/servers/toolbar.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/settings/theme_editor_dialog.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show FitFirst, Label, SkinButton;
import 'package:rehlsw/ui/widgets/paint.dart' show LogoMark;
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw/web/web_layout.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'qa_fonts.dart' show loadRealFonts;
import 'support.dart';

Finder _k(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('2003 classic filter bar at 1020px shows unclipped checkboxes, Reset, activeFilterSuffix, and fitted Game column', (t) async {
    await t.runAsync(loadRealFonts);
    const cs16 = 'Counter-Strike 1.6';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        cs16: <ServerRecord>[
          rec('Dust2 Classic', '198.51.100.10', 27015, game: cs16, players: 16, max: 32, ping: 22, map: 'de_dust2'),
        ],
      },
    );
    final m = model(net: net);
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(cs16);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setRcon(false);
    await pumpApp(t, m, ui: ui, size: const Size(1020, 744));
    await t.pump();
    await t.pump();

    // All checkboxes and Reset button fit inside the 1020 px window without horizontal clipping.
    final bar = t.getRect(_k('classic-filters'));
    final reset = _k('filter:reset');
    expect(reset, findsOneWidget);
    expect(t.getRect(reset).right, lessThanOrEqualTo(bar.right + 0.5));
    expect(t.getRect(_k('check:Hide unresponsive')).right, lessThanOrEqualTo(bar.right + 0.5));
    expect(t.getRect(_k('check:Hide fake servers')).right, lessThanOrEqualTo(bar.right + 0.5));

    // Reset button is disabled at defaults, activates when a filter changes, and resets cleanly.
    expect(t.widget<SkinButton>(reset).onTap, isNull);
    m.setFilters(hasPlayers: true);
    await t.pump();
    expect(t.widget<SkinButton>(reset).onTap, isNotNull);
    final filtersBtn = t.widget<SkinButton>(_k('button:filters'));
    expect(filtersBtn.suffix, ' (1)');
    await t.tap(reset);
    await t.pump();
    expect(m.fHasPlayers, isFalse);
    expect(t.widget<SkinButton>(_k('button:filters')).suffix, '');

    // Classic Game column expands past 95 px (capped <= 136 px) for Counter-Strike 1.6.
    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    expect(ctl.width('Game'), greaterThan(95));
    expect(ctl.width('Game'), lessThanOrEqualTo(140));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('German UI: Punkte header and Favorite star stay unclipped with Copy IP fallback, and Anticheat fits in Preview', (t) async {
    await t.runAsync(loadRealFonts);
    final tmpLang = Directory.systemTemp.createTempSync('rehlsw-ui-polish-lang');
    addTearDown(() {
      Lang.use('English', const <String, String>{});
      if (tmpLang.existsSync()) tmpLang.deleteSync(recursive: true);
    });
    final langFiles = Lang.files(const plat.IoFs(), '../data', tmpLang.path);
    Lang.load(langFiles, 'German');

    final net = q3Net()
      ..moreRules = const <(String, String)>[
        ('etadmin_mod', '1.8.1.3746 with MetaMod 1.21p38, YAPB Bot 4.8.1435, StatsMe 2.8.3'),
        ('sv_punkbuster', '1'),
      ];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[2]);
    final ui = UiSettings(m.settings)
      ..setInfo(true)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1020, 744));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    await t.pump();
    await t.pump();

    // German Score header ("Punkte") does not truncate with ellipsis.
    final playersHeader = _k('header:players');
    final punkteFinder = find.descendant(of: playersHeader, matching: find.text('Punkte'));
    expect(punkteFinder, findsWidgets);
    for (final e in find.descendant(of: punkteFinder, matching: find.byType(RichText)).evaluate()) {
      expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
    }

    // Quick actions fall back cleanly so Favorite star never clips past FitFirst right edge.
    final fav = _k('details:favorite');
    final fitFirst = find.ancestor(of: fav, matching: find.byType(FitFirst));
    expect(fitFirst, findsOneWidget);
    expect(t.getRect(fav).right, lessThanOrEqualTo(t.getRect(fitFirst).right + 0.5));
    // Verify Copy IP fallback activates when narrow (240 px info column).
    ui.setBandColumn('info', 240);
    await t.pump();
    await t.pump();
    await t.pump();
    expect(t.getRect(fav).right, lessThanOrEqualTo(t.getRect(fitFirst).right + 0.5));
    expect(
      find.descendant(of: _k('details:copy'), matching: find.text('IP kopieren')).evaluate().isNotEmpty ||
          find.descendant(of: _k('details:copy'), matching: find.text('Kopieren')).evaluate().isNotEmpty,
      isTrue,
    );

    // Preview Anticheat row is positioned above Version/AddOns and fully visible inside details:info.
    final infoRect = t.getRect(_k('details:info'));
    final acFinder = find.descendant(of: _k('details:info'), matching: find.text('Anticheat'));
    final verFinder = find.descendant(of: _k('details:info'), matching: find.text('Version'));
    expect(acFinder, findsOneWidget);
    expect(verFinder, findsOneWidget);
    expect(t.getRect(acFinder).top, lessThan(t.getRect(verFinder).top));
    expect(t.getRect(acFinder).bottom, lessThanOrEqualTo(infoRect.bottom + 0.5));

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('narrow 1020px modern window keeps Players column visible despite wide Game and Mode strings', (t) async {
    await t.runAsync(loadRealFonts);
    const game = 'Counter-Strike: Global Offensive';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        game: <ServerRecord>[
          rec(
            'Very Long Community Retake Server #1',
            '198.51.100.30',
            27015,
            game: game,
            mode: 'Competitive Retakes 5v5',
            players: 10,
            max: 10,
            ping: 24,
            map: 'de_inferno',
          ),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(game);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1020, 744));
    await t.pump();
    await t.pump();

    final listRect = t.getRect(find.byType(ServerList));
    final playersHeader = t.getRect(_k('header:Players'));
    expect(playersHeader.left, greaterThanOrEqualTo(listRect.left));
    expect(playersHeader.right, lessThanOrEqualTo(listRect.right + 0.5));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('TrayPicture adapts colors to Dark and Light themes and keeps 2003 classic artwork in 2003 Original', (t) async {
    Future<({bool hasLogoMark, Color clockColor, CustomPainter painter})> inspect(RehlswColors colors) async {
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(colors: colors, child: const Center(child: TrayPicture())),
        ),
      );
      await t.pump();
      final logoMarks = find.descendant(of: find.byType(TrayPicture), matching: find.byType(LogoMark));
      final clock = t.widget<Text>(find.descendant(of: find.byType(TrayPicture), matching: find.text('10:41 AM')));
      final paint = t.widget<CustomPaint>(
        find.descendant(of: find.byType(TrayPicture), matching: find.byType(CustomPaint)).first,
      );
      return (hasLogoMark: logoMarks.evaluate().isNotEmpty, clockColor: clock.style!.color!, painter: paint.painter!);
    }

    final dark = await inspect(RehlswColors.dark);
    expect(dark.hasLogoMark, isTrue);
    expect(dark.clockColor, RehlswColors.dark.text);

    final light = await inspect(RehlswColors.bright);
    expect(light.hasLogoMark, isTrue);
    expect(light.clockColor, RehlswColors.bright.text);
    expect(light.clockColor, isNot(dark.clockColor));
    expect(light.painter.shouldRepaint(dark.painter), isTrue);

    final classic = await inspect(classic2003Original);
    expect(classic.hasLogoMark, isFalse);
    expect(classic.clockColor, const Color(0xFF000000));
    expect(classic.painter.shouldRepaint(dark.painter), isTrue);
  });

  testWidgets('BandGraph renders 1px border and dynamic scale height for 21ms DayZ pings', (t) async {
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.bright,
          child: const Center(child: BandGraph(pings: <int>[21, 21, 21], width: 200, height: 32)),
        ),
      ),
    );
    await t.pump();
    final container = t.widget<Container>(_k('latency-graph'));
    final deco = container.decoration! as BoxDecoration;
    expect(deco.border, isNotNull);
    expect(bandGraphScale(const <int>[21, 21, 21]), 100);
    expect(bandGraphBar(21, 26, top: 100), greaterThanOrEqualTo(5.0));
  });

  testWidgets('Server info displays latency with ms unit', (t) async {
    await t.runAsync(loadRealFonts);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(600, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 480,
          height: 580,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view[2], onConnect: (_) {}, onClose: () {}),
        ),
      ),
    );
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    await t.pump();

    final latField = _k('info-field:Latency');
    expect(latField, findsOneWidget);
    final label = t.widget<Label>(find.descendant(of: latField, matching: find.byType(Label)));
    expect(label.text, endsWith(' ms'));
    expect(int.tryParse(label.text.replaceAll(' ms', '')), greaterThan(0));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Web parity: desktop webLite TitleBar reads reHLSW Web and MobileServersShell shows activeFilterSuffix at 360px', (t) async {
    await t.runAsync(loadRealFonts);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setFilters(false);

    // Desktop webLite TitleBar
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        child: ServersWindow(
          model: m,
          ui: ui,
          launcher: FakeLauncher(),
          store: MemStore(),
          system: FakeSystem(),
          hasGames: false,
          webLite: true,
        ),
      ),
    );
    await t.pump();
    final bar = t.widget<TitleBar>(find.byType(TitleBar));
    expect(bar.title, 'reHLSW Web');

    // MobileServersShell at 360px width shows activeFilterSuffix with zero overflow
    await t.pumpWidget(const SizedBox());
    t.view.physicalSize = const Size(360, 780);
    await t.pumpWidget(
      RehlswHost(
        child: WebLayoutScope(
          viewport: WebViewport.mobile,
          child: ServersWindow(
            model: m,
            ui: ui,
            launcher: FakeLauncher(),
            store: MemStore(),
            system: FakeSystem(),
            hasGames: false,
            webLite: true,
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(MobileServersShell), findsOneWidget);
    expect(_k('mobile:filters-suffix'), findsNothing);

    m.setFilters(geoRegion: 'EU');
    await t.pump();
    expect(_k('mobile:filters-suffix'), findsOneWidget);
    expect(t.widget<Label>(_k('mobile:filters-suffix')).text, '(EU)');
    expect(t.takeException(), isNull);

    m.setFilters(hasPlayers: true);
    await t.pump();
    expect(t.widget<Label>(_k('mobile:filters-suffix')).text, '(2)');
    expect(t.takeException(), isNull);

    m.resetFilters();
    await t.pump();
    expect(_k('mobile:filters-suffix'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('High-DPI & long-locale regressions: IgnoredServers, ThemeEditor, Settings tabs, Toolbar, MobileFilter', (t) async {
    await t.runAsync(loadRealFonts);
    final tmpLang = Directory.systemTemp.createTempSync('rehlsw-dpi-reg-lang');
    addTearDown(() {
      Lang.use('English', const <String, String>{});
      if (tmpLang.existsSync()) tmpLang.deleteSync(recursive: true);
    });
    final langFiles = Lang.files(const plat.IoFs(), '../data', tmpLang.path);
    addTearDown(t.view.reset);

    Widget scaledHost(UiSettings ui, Widget child, double scale, {bool hc = false}) => MediaQuery(
      data: MediaQueryData.fromView(t.view).copyWith(textScaler: TextScaler.linear(scale), highContrast: hc),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: ui,
          child: Overlay(key: UniqueKey(), initialEntries: <OverlayEntry>[OverlayEntry(builder: (_) => child)]),
        ),
      ),
    );

    void expectNoButtonClip(WidgetTester t, String tag) {
      for (final el in find.byType(SkinButton).evaluate()) {
        final btn = el.widget as SkinButton;
        if (btn.iconOnly) continue;
        for (final re in find.descendant(of: find.byWidget(btn), matching: find.byType(RichText)).evaluate()) {
          expect((re.renderObject! as RenderParagraph).didExceedMaxLines, isFalse, reason: '$tag clipped "${btn.label}"');
        }
      }
    }

    // 1. IgnoredServers & ThemeEditor at 2.0x in German/Greek across Dark, Light, 2003, High-Contrast: zero overflows.
    for (final loc in const <String>['German', 'Greek']) {
      Lang.load(langFiles, loc);
      for (final th in const <(String, String, bool)>[
        ('reHLSW', 'reHLSW Dark', false),
        ('reHLSW', 'reHLSW Bright', false),
        ('2003', '2003 Original', false),
        ('reHLSW', 'Black & White', true),
      ]) {
        final m = model(net: q3Net());
        m.settings
          ..set('ui.skin', th.$1)
          ..set('ui.theme', th.$2);
        final ui = UiSettings(m.settings);
        t.view.physicalSize = const Size(900, 700);
        t.view.devicePixelRatio = 1;

        late BuildContext ctx;
        await t.pumpWidget(scaledHost(ui, Builder(builder: (c) { ctx = c; return const SizedBox(width: 900, height: 700); }), 1.0, hc: th.$3));
        await t.pump();
        showIgnoredServers(ctx, m);
        await t.pump();
        expect(t.takeException(), isNull, reason: 'IgnoredServers 1.0x $loc ${th.$2}');
        // At 1.0x, Stop ignoring and Close stay side by side on one row (never stacked unnecessarily).
        final stopRect1x = t.getRect(_k('ignored:stop'));
        final closeRect1x = t.getRect(_k('ignored:close'));
        expect((stopRect1x.top - closeRect1x.top).abs(), lessThan(2.0), reason: 'IgnoredServers 1.0x stacked $loc ${th.$2}');

        await t.pumpWidget(scaledHost(ui, Builder(builder: (c) { ctx = c; return const SizedBox(width: 900, height: 700); }), 2.0, hc: th.$3));
        await t.pump();
        showIgnoredServers(ctx, m);
        await t.pump();
        expect(t.takeException(), isNull, reason: 'IgnoredServers 2.0x $loc ${th.$2}');

        final sctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
        await t.pumpWidget(scaledHost(ui, Builder(builder: (c) { ctx = c; return const SizedBox(width: 900, height: 700); }), 2.0, hc: th.$3));
        await t.pump();
        showThemeEditor(ctx, sctl);
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        expect(t.takeException(), isNull, reason: 'ThemeEditor $loc ${th.$2}');
        // Vertical drag inside SV pad changes hex color without letting the scrollable panel hijack the gesture.
        final hexField = find.descendant(of: _k('theme-ed:hex'), matching: find.byType(EditableText));
        final hexBefore = t.widget<EditableText>(hexField).controller.text;
        final padRect = t.getRect(_k('theme-ed:sv-pad'));
        await t.dragFrom(Offset(padRect.center.dx, padRect.top + 8), Offset(0, padRect.height - 16));
        await t.pump();
        expect(t.widget<EditableText>(hexField).controller.text, isNot(hexBefore), reason: 'SV vertical drag $loc ${th.$2}');
        expect(t.takeException(), isNull);

        // 2. SettingsInterfaceTab (Greek 1.0x + 2.0x) and SettingsMastersTab (2003 1.5x): zero clipped buttons.
        for (final sc in const <double>[1.0, 1.5, 2.0]) {
          final sz = SettingsWindow.visibleSizeFor(ui);
          t.view.physicalSize = Size(sz.width.clamp(560, 1280), sz.height.clamp(560, 900));
          sctl.tab = SettingsTab.interfaceTab;
          await t.pumpWidget(
            scaledHost(
              ui,
              SizedBox(
                width: t.view.physicalSize.width,
                height: t.view.physicalSize.height,
                child: SettingsWindow(ctl: sctl, iconOf: (_) => 'quake3', onClose: () {}),
              ),
              sc,
              hc: th.$3,
            ),
          );
          await t.pump();
          expect(t.takeException(), isNull);
          expectNoButtonClip(t, 'SettingsInterface/$loc/${th.$2}/${sc}x');

          if (th.$1 == '2003') {
            sctl.tab = SettingsTab.masters;
            await t.pumpWidget(
              scaledHost(
                ui,
                SizedBox(
                  width: t.view.physicalSize.width,
                  height: t.view.physicalSize.height,
                  child: SettingsWindow(ctl: sctl, iconOf: (_) => 'quake3', onClose: () {}),
                ),
                sc,
                hc: th.$3,
              ),
            );
            await t.pump();
            expect(t.takeException(), isNull);
            expectNoButtonClip(t, 'SettingsMasters/$loc/${th.$2}/${sc}x');
          }
        }

        sctl.dispose();
        await t.pumpWidget(const SizedBox());
        m.dispose();
      }
    }

    // 3. ServersToolbar switches to icon-only mode under 1.5x textScaler at 1024px in Greek (no clipped Refresh all).
    Lang.load(langFiles, 'Greek');
    final mTb = model(net: q3Net());
    final uiTb = UiSettings(mTb.settings);
    t.view.physicalSize = const Size(1024, 100);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(
      scaledHost(
        uiTb,
        ServersToolbar(
          width: 1024,
          onSidebar: () {},
          tab: 0,
          onTab: (_) {},
          autoRetry: false,
          onQuickRefresh: () {},
          onRefreshAll: () {},
          onInfo: () {},
        ),
        1.5,
      ),
    );
    await t.pump();
    expect(t.widget<SkinButton>(_k('button:all')).iconOnly, isTrue);
    expect(t.takeException(), isNull);

    // 4. MobileFilterSheet at 360x640, 2.0x German: Reset and Close stack cleanly with zero clipping.
    Lang.load(langFiles, 'German');
    t.view.physicalSize = const Size(360, 640);
    await t.pumpWidget(
      scaledHost(
        uiTb,
        WebLayoutScope(
          viewport: WebViewport.mobile,
          child: SizedBox(width: 360, height: 640, child: MobileFilterSheet(model: mTb, onClose: () {})),
        ),
        2.0,
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    expectNoButtonClip(t, 'MobileFilter/German/2.0x');

    await t.pumpWidget(const SizedBox());
    mTb.dispose();
  });

  testWidgets('2003 Settings keeps clean non-overlapping layout at 1.0x, DPI textScaler 1.25x..2.0x, and max text zoom', (t) async {
    await t.runAsync(loadRealFonts);
    addTearDown(t.view.reset);

    void expectNoOverlap(Rect a, Rect b, String reason) {
      final inter = a.intersect(b);
      expect(inter.width <= 0 || inter.height <= 0, isTrue, reason: '$reason (overlap ${inter.width.toStringAsFixed(1)}x${inter.height.toStringAsFixed(1)})');
    }

    final maxStep = plat.Settings().chatFont.range.max;
    for (final (zoomStep, textScale, sz, label) in <(int, double, Size, String)>[
      (0, 1.0, SettingsWindow.size2003, '1.0x normal'),
      (0, 1.25, SettingsWindow.size2003, '1.25x DPI'),
      (0, 1.5, SettingsWindow.size2003, '1.5x DPI'),
      (0, 2.0, SettingsWindow.size2003, '2.0x DPI'),
      (maxStep, 1.0, SettingsWindow.size2003, 'uxMaxText 560x570'),
      (maxStep, 1.0, const Size(560, 514), 'uxMaxText 560x514'),
    ]) {
      final settings = plat.Settings()
        ..zoomStep = zoomStep
        ..set('ui.skin', '2003')
        ..set('ui.theme', '2003 Original');
      final ui = UiSettings(settings);
      final sctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(sctl.dispose);
      // Select Quake 3 on Master Servers so the non-Steam Default button is shown.
      sctl.selectMasterByKey('quake3');

      t.view.physicalSize = Size(sz.width + 40, sz.height + 40);
      t.view.devicePixelRatio = 1;

      Widget host() => MediaQuery(
        data: MediaQueryData.fromView(t.view).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              key: UniqueKey(),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: sz.width,
                      height: sz.height,
                      child: SettingsWindow(ctl: sctl, iconOf: (_) => 'quake3', onClose: () {}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      // 1. Interface tab: auto-refresh dropdown never overlaps GeoIP checkboxes; all 5 combos stay inside window.
      sctl.tab = SettingsTab.interfaceTab;
      await t.pumpWidget(host());
      await t.pump();
      expect(t.takeException(), isNull, reason: 'Interface $label');

      final winRect = t.getRect(_k('settings-window'));
      final autoRefresh = t.getRect(_k('settings:auto-refresh-seconds'));
      final splitEu = t.getRect(_k('settings:split-eu-regions'));
      final filterCountry = t.getRect(_k('settings:filter-by-country'));
      final hideFakes = t.getRect(_k('settings:hide-fake-players'));
      expectNoOverlap(autoRefresh, splitEu, 'General auto-refresh vs split-eu-regions ($label)');
      expectNoOverlap(autoRefresh, filterCountry, 'General auto-refresh vs filter-by-country ($label)');
      expectNoOverlap(autoRefresh, hideFakes, 'General auto-refresh vs hide-fake-players ($label)');
      expect(autoRefresh.width, 72.0, reason: '2003 auto-refresh keeps 72 px width ($label)');
      expect(autoRefresh.bottom, lessThanOrEqualTo(splitEu.top), reason: 'auto-refresh stays above Location group ($label)');
      for (final key in const <String>['settings:skin', 'settings:theme', 'settings:density', 'settings:start-window']) {
        expect(t.getRect(_k(key)).right, lessThanOrEqualTo(winRect.right - 9), reason: '$key stays inside 2003 frame ($label)');
      }

      // 2. Master Servers tab: Default button never overlaps bottom New game... button.
      sctl.tab = SettingsTab.masters;
      await t.pumpWidget(host());
      await t.pump();
      expect(t.takeException(), isNull, reason: 'Masters $label');

      final mastersDefault = t.getRect(_k('settings:masters-default'));
      final newGame = t.getRect(_k('settings:masters:New game...'));
      expectNoOverlap(mastersDefault, newGame, 'Masters Default vs New game... ($label)');
      expect(mastersDefault.bottom, lessThanOrEqualTo(newGame.top), reason: 'Masters Default sits above bottom bar ($label)');

      await t.pumpWidget(const SizedBox());
    }

    // 3. Live zoom transition (0 -> maxStep -> 0) keeps SettingsMastersTab mounted without dropping unsaved edits.
    final liveSettings = plat.Settings()
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    final liveUi = UiSettings(liveSettings);
    final liveCtl = SettingsController(ui: liveUi, catalog: catalog, fs: plat.MemFs(), userDir: '/user')
      ..selectMasterByKey('quake3')
      ..tab = SettingsTab.masters;
    addTearDown(liveCtl.dispose);
    t.view.physicalSize = const Size(600, 610);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: liveUi,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => Center(
                  child: SizedBox(
                    width: SettingsWindow.size2003.width,
                    height: SettingsWindow.size2003.height,
                    child: SettingsWindow(ctl: liveCtl, iconOf: (_) => 'quake3', onClose: () {}),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    final editFinder = _k('settings:masters-edit');
    await t.enterText(editFinder, 'custom.master.example:27950');
    await t.pump();
    liveUi.stepText(maxStep);
    await t.pump();
    expect(t.widget<EditableText>(editFinder).controller.text, 'custom.master.example:27950');
    liveUi.resetText();
    await t.pump();
    expect(t.widget<EditableText>(editFinder).controller.text, 'custom.master.example:27950');
    await t.pumpWidget(const SizedBox());
  });
}
