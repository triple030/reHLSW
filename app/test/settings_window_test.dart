import 'dart:convert';
import 'dart:io' show Directory;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/feed_auth.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/pixel_parts.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show Px;
import 'package:rehlsw/ui/servers/bottom_parts.dart' show NavBar;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw/ui/settings/settings_2003.dart' show Tab2003;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/settings/tab_interface.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show SkinButton;
import 'package:rehlsw/ui/widgets/desktop_app.dart' show DesktopAppNotice, desktopAppUrl, openDesktopApp;
import 'package:rehlsw/ui/widgets/field.dart' show SkinField;
import 'package:rehlsw/ui/widgets/paint.dart' show SkinIcon;
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw/ui/window/window_keys.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'qa_fonts.dart' show loadRealFonts;
import 'support.dart';

void main() {
  test('SettingsController applies Interface settings; no usage statistics (15 B70)', () async {
    final s = plat.Settings();
    final ui = UiSettings(s);
    final fs = plat.MemFs();
    var savedNow = 0;

    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: fs,
      userDir: '/user',
      saveNow: () => savedNow++,
    );

    // Skin and theme apply live (S23, S28)
    expect(ui.skin, 'reHLSW');
    expect(ui.theme, 'reHLSW Dark');
    expect(ui.bright, isFalse);
    ctl.selectTheme('reHLSW Bright');
    expect(ui.bright, isTrue);
    ctl.selectSkin('2003');
    expect(ui.skin, '2003');
    expect(ui.theme, '2003 Original');
    ctl.selectDensity(plat.SizePreset.large);
    expect(ui.preset, plat.SizePreset.large);

    // Language template creation (S66)
    ctl.createLanguageTemplate();
    expect(fs.exists('/user/lang/_template.txt'), isTrue);

    // Interface toggles persist immediately, and Apply saves + confirms (S11, S74)
    ctl
      ..setLanguage('German')
      ..setCloseOnLaunch(true)
      ..setAutoUpdates(false);
    await ctl.setRegisterLinks(true);
    expect(s.getBool('app.closeOnLaunch', false), isTrue);
    expect(s.onUnless0('update.auto'), isFalse);
    expect(s.getBool('links.register', false), isTrue);
    expect(savedNow, 3);

    ctl.apply();

    expect(savedNow, 4);
    expect(s.language, 'German');
    expect(s.getBool('app.closeOnLaunch', false), isTrue);
    expect(s.onUnless0('update.auto'), isFalse);
    expect(s.getBool('links.register', false), isTrue);
    expect(s.ini.keys.where((k) => k.startsWith('telemetry.')), isEmpty);
    expect(ctl.note, 'Settings saved.');
  });

  for (final skin in const <String>['reHLSW', '2003']) {
    testWidgets('Settings update.auto and links.register toggles persist immediately ($skin)', (t) async {
      final s = plat.Settings();
      final ui = UiSettings(s)..setSkin(skin);
      var saved = 0;
      final linkCalls = <bool>[];
      var explicitSeen = false;
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        saveNow: () => saved++,
        onRegisterLinks: (v) {
          explicitSeen = isExplicitDeepLink;
          linkCalls.add(v);
          return true;
        },
      );
      addTearDown(ctl.dispose);
      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.pumpWidget(
        RehlswHost(
          colors: ui.colors,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect((ctl.autoUpdates, ctl.registerLinks), (true, false), reason: skin);

      await t.tap(find.byKey(const ValueKey<String>('settings:update-auto')));
      await t.pumpAndSettle();
      expect(s.onUnless0('update.auto'), isFalse, reason: skin);

      await t.tap(find.byKey(const ValueKey<String>('settings:links-register')));
      await t.pumpAndSettle();
      expect(explicitSeen, isTrue, reason: skin);
      expect(s.getBool('links.register', false), isTrue, reason: skin);
      expect(linkCalls, <bool>[true], reason: skin);
      expect(saved, 2, reason: skin);
    });

    testWidgets('Settings links.register reflects OS state and reverts when registration fails ($skin)', (t) async {
      final s = plat.Settings();
      final ui = UiSettings(s)..setSkin(skin);
      var osRegistered = false;
      var allowRegister = false;
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        isLinksRegistered: () => osRegistered,
        onRegisterLinks: (v) async {
          if (!allowRegister) return false;
          osRegistered = v;
          return true;
        },
      );
      addTearDown(ctl.dispose);
      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.pumpWidget(
        RehlswHost(
          colors: ui.colors,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(ctl.registerLinks, isFalse, reason: skin);

      await t.tap(find.byKey(const ValueKey<String>('settings:links-register')));
      await t.pumpAndSettle();
      expect(ctl.registerLinks, isFalse, reason: skin);
      expect(s.getBool('links.register', false), isFalse, reason: skin);
      expect(ctl.noteError, isTrue, reason: skin);

      allowRegister = true;
      await t.tap(find.byKey(const ValueKey<String>('settings:links-register')));
      await t.pumpAndSettle();
      expect(ctl.registerLinks, isTrue, reason: skin);
      expect(s.getBool('links.register', false), isTrue, reason: skin);
    });

    testWidgets('Settings disables update.auto and links.register toggles when package-managed ($skin)', (t) async {
      final s = plat.Settings();
      final ui = UiSettings(s)..setSkin(skin);
      var saved = 0;
      final linkCalls = <bool>[];
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        saveNow: () => saved++,
        onRegisterLinks: (v) {
          linkCalls.add(v);
          return true;
        },
        packageManaged: true,
        linksManagedExternally: true,
      );
      addTearDown(ctl.dispose);
      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.pumpWidget(
        RehlswHost(
          colors: ui.colors,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey<String>('settings:update-auto')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('settings:links-register')));
      await t.pumpAndSettle();
      expect(linkCalls, isEmpty, reason: skin);
      expect(saved, 0, reason: skin);
      expect(
        WinDesktopPlatform.isWindowsDeepLinkManagedExternally(
          r'C:\Program Files\WindowsApps\triple030.reHLSW\rehlsw.exe',
          fileExists: (p) => p == r'C:\Program Files\WindowsApps\triple030.reHLSW\.packaged',
        ),
        isTrue,
      );
      expect(
        WinDesktopPlatform.isWindowsDeepLinkManagedExternally(
          r'C:\Users\Peer\AppData\Local\Programs\reHLSW\rehlsw.exe',
          fileExists: (_) => false,
        ),
        isFalse,
      );
    });
  }

  test('13 S19m: Apply says Settings saved only when settings.json took it; a held file or a refused folder is said in red', () {
    for (final (held, refused, note) in <(bool, bool, String)>[
      (false, false, 'Settings saved.'),
      (true, false, 'A data file is in use by another program: changes are not kept.'),
      (false, true, 'The data folder cannot be written: changes are not kept.'),
    ]) {
      final fs = held ? _HeldFs() : plat.MemFs();
      fs.write('/user/settings.json', utf8.encode('{}'));
      final store = plat.SettingsStore(fs: fs, dir: '/user', errorLine: (_) {}, pause: (_) {})..load();
      if (refused) {
        fs.readOnlyDirs.add('/user');
      }
      final ctl = SettingsController(
        ui: UiSettings(store.current),
        catalog: catalog,
        fs: fs,
        userDir: '/user',
        saveNow: store.saveNow,
        saveProblem: () => SettingsController.problemOf(store),
      );
      ctl
        ..setStartWindow('Games')
        ..apply();
      expect((ctl.note, ctl.noteError), (note, held || refused), reason: 'held $held, refused $refused');
      expect(store.current.get('app.startWindow'), 'Games', reason: 'the choice applies for this run');
      ctl.dispose();
    }
  });

  test('SettingsController saves Steam Web API key only in ProtectedStore and edits/resets game masters', () {
    final s = plat.Settings();
    final ui = UiSettings(s);
    final store = MemStore();
    final fs = plat.MemFs();
    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: fs,
      userDir: '/user',
      store: store,
    );

    // Steam key validation and protected storage
    final steamAll = ctl.filteredMasterGames.first;
    expect(steamAll.isSteamAll, isTrue);
    ctl.selectMasterGame(steamAll);
    ctl.applyMasters('not-hex');
    expect(ctl.noteError, isTrue);
    expect(store.read('steam.key'), isNull);
    // 03 rule 48: a key is 32 hex; a shorter one was saved and then never used by a scan
    ctl.applyMasters('0123456789ABCDEF');
    expect(ctl.noteError, isTrue);
    expect(store.read('steam.key'), isNull);

    ctl.applyMasters('0123456789ABCDEF0123456789ABCDEF');
    expect(ctl.noteError, isFalse);
    expect(store.read('steam.key'), '0123456789ABCDEF0123456789ABCDEF');
    expect(s.get('steam.key'), '');

    // Game master override + default reset
    final q3 = ctl.filteredMasterGames.firstWhere((g) => g.def?.key == 'quake3');
    ctl.selectMasterGame(q3);
    // 13 S19e: the slot goes into games_user.yml (03 rule 61), where the scans read it; the settings hold no copy
    String file() => utf8.decode(fs.read('/user/games_user.yml', max: 1 << 20)!);
    ctl.applyMasters('master.example.org:27950');
    expect(file(), 'masters:\n  dpmaster:\n    - master.example.org:27950\n');
    expect(s.ini.keys.where((k) => k.startsWith('masters.')), isEmpty);
    ctl.resetMastersToDefault();
    expect(file(), isNot(contains('dpmaster')));
  });

  testWidgets('NavBar Settings button opens Settings window, switches all 4 tabs, applies live, and closes on Esc', (t) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    await pumpApp(t, m, ui: ui, store: MemStore());

    // Open Settings via NavBar
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('settings-window')), findsOneWidget);

    // Interface tab: switch density live and click Apply
    await t.tap(find.byKey(const ValueKey<String>('seg:Large')));
    await t.pumpAndSettle();
    expect(ui.preset, plat.SizePreset.large);

    await t.tap(find.byKey(const ValueKey<String>('settings:apply')));
    await t.pumpAndSettle();
    expect(find.text('Settings saved.'), findsOneWidget);

    // Switch through Master Servers, Supported Games
    await t.tap(find.byKey(const ValueKey<String>('settings-tab:masters')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('settings:masters-filter')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('settings:apply')), findsNothing);

    await t.ensureVisible(find.byKey(const ValueKey<String>('settings-tab:games')));
    await t.tap(find.byKey(const ValueKey<String>('settings-tab:games')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('settings:games-filter')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('settings:find-installed')), findsOneWidget);

    // Close via Esc
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('settings-window')), findsNothing);
  });

  testWidgets('Top-level SettingsHost keeps TitleBar draggable (closeOnly=true, onClose=null)', (t) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: SettingsWindow.defaultSize.width,
          height: SettingsWindow.defaultSize.height,
          child: SettingsHost(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user', iconOf: (_) => 'quake3'),
        ),
      ),
    );
    await t.pumpAndSettle();
    final bar = t.widget<TitleBar>(find.byType(TitleBar));
    expect(bar.closeOnly, isTrue);
    expect(bar.onClose, isNull);
    final closeSize = t.getSize(find.byKey(const ValueKey<String>('settings:close')));
    final applySize = t.getSize(find.byKey(const ValueKey<String>('settings:apply')));
    expect(closeSize.height, lessThanOrEqualTo(24));
    expect(applySize.height, lessThanOrEqualTo(24));
  });

  testWidgets('Changing Theme in Settings updates RehlswTheme live in main app and Settings without pressing Apply (13 S28)', (t) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    await pumpApp(t, m, ui: ui, store: MemStore());

    expect(RehlswTheme.of(t.element(find.byType(ServerList))), RehlswColors.dark);

    // Open Settings via NavBar
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    expect(RehlswTheme.of(t.element(find.byKey(const ValueKey<String>('settings-window')))), RehlswColors.dark);

    // Open Theme choice box and pick reHLSW Bright (do NOT click Apply)
    await t.tap(find.byKey(const ValueKey<String>('settings:theme')));
    await t.pumpAndSettle();
    await t.tap(find.text('reHLSW Bright').last);
    await t.pumpAndSettle();

    expect(ui.bright, isTrue);
    expect(RehlswTheme.of(t.element(find.byType(ServerList))), RehlswColors.bright);
    expect(RehlswTheme.of(t.element(find.byKey(const ValueKey<String>('settings-window')))), RehlswColors.bright);

    // Switch back to reHLSW Dark live
    await t.tap(find.byKey(const ValueKey<String>('settings:theme')));
    await t.pumpAndSettle();
    await t.tap(find.text('reHLSW Dark').last);
    await t.pumpAndSettle();

    expect(ui.bright, isFalse);
    expect(RehlswTheme.of(t.element(find.byType(ServerList))), RehlswColors.dark);
    expect(RehlswTheme.of(t.element(find.byKey(const ValueKey<String>('settings-window')))), RehlswColors.dark);
  });

  testWidgets('What is sent dialog opens and closes, Friends Photo button fits, Steam API link and live Master test work (15 B61, 03 rule 64)', (t) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    final openedUrls = <String>[];
    final desktop = _FakeDesktop(openedUrls);
    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      desktop: desktop,
      testSteamKeyFn: (key) async => const MasterProbeResult(
        master: 'api.steampowered.com',
        ip: '23.51.14.12',
        port: 443,
        ok: true,
        count: 1,
        ms: 42,
        note: 'Key accepted by Steam',
        showCount: false,
      ),
      testMasterEntryFn: (d, slot, entry) async => const MasterProbeResult(
        master: 'master.quake3arena.com',
        ip: '192.246.40.56',
        port: 27950,
        ok: true,
        count: 120,
        ms: 35,
      ),
    );
    addTearDown(ctl.dispose);

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: SettingsWindow.defaultSize.width,
          height: SettingsWindow.defaultSize.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();

    // 1. Check for updates button is wide enough to avoid clipping, Apply is left of Close; no Privacy part (13 S70a)
    final updatesSize = t.getSize(find.byKey(const ValueKey<String>('settings:check-updates')));
    expect(updatesSize.width, greaterThanOrEqualTo(134));
    expect(
      t.getTopLeft(find.byKey(const ValueKey<String>('settings:apply'))).dx,
      lessThan(t.getTopLeft(find.byKey(const ValueKey<String>('settings:close'))).dx),
    );
    expect(find.byKey(const ValueKey<String>('settings:privacy-info')), findsNothing);

    // 2. Master Servers: Steam entry shows explanation + clickable steamcommunity.com/dev/apikey link
    await t.tap(find.byKey(const ValueKey<String>('settings-tab:masters')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('settings:master-game:steam:all')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('settings:steam-apikey-link')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('settings:steam-apikey-link')));
    expect(openedUrls, <String>['https://steamcommunity.com/dev/apikey']);

    // 4. Master Servers: live Test calls master probe and prints IP, count, ms
    await t.enterText(find.byKey(const ValueKey<String>('settings:masters-filter')), 'Quake 3');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('settings:master-game:quake3')));
    await t.pumpAndSettle();
    // the old app's longer label (Check connection) may lie past the test font's room: its action is pressed
    t.widget<SkinButton>(find.byKey(const ValueKey<String>('settings:masters-test'))).onTap!();
    await t.pumpAndSettle();
    expect(ctl.masterLog.any((l) => l.contains('[OK]') && l.contains('192.246.40.56:27950') && l.contains('120 servers') && l.contains('35 ms')), isTrue);
  });

  for (final preset in const <plat.SizePreset>[plat.SizePreset.compact, plat.SizePreset.normal, plat.SizePreset.large]) {
    testWidgets('SettingsWindow at ${preset.name} shows General Option 1 layout cleanly without clipping and has no sound alerts', (t) async {
      final s = plat.Settings()..set('ui.density', preset.name);
      final ui = UiSettings(s);
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      final size = SettingsWindow.visibleSizeFor(ui);
      await t.binding.setSurfaceSize(Size(size.width + 40, size.height + 40));
      addTearDown(() => t.binding.setSurfaceSize(null));

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('settings:sound-admin')), findsNothing);
      expect(find.byKey(const ValueKey<String>('settings:sound-freeslot')), findsNothing);

      final closeRect = t.getRect(find.byKey(const ValueKey<String>('settings:close-on-launch')));
      final linksRect = t.getRect(find.byKey(const ValueKey<String>('settings:links-register')));
      final updateAutoRect = t.getRect(find.byKey(const ValueKey<String>('settings:update-auto')));
      final hideFakesRect = t.getRect(find.byKey(const ValueKey<String>('settings:hide-fake-players')));
      final geoRect = t.getRect(find.byKey(const ValueKey<String>('settings:geoip-enabled')));
      final applyRect = t.getRect(find.byKey(const ValueKey<String>('settings:apply')));

      // Left column: Behavior (close-on-launch, links) above About reHLSW (update-auto).
      expect(linksRect.left, closeOrEqual(closeRect.left, 2), reason: 'Behavior toggles aligned in left column');
      expect(updateAutoRect.top, greaterThan(linksRect.bottom), reason: 'About reHLSW stands below Behavior');
      expect(updateAutoRect.bottom, lessThan(applyRect.top), reason: 'Left column not clipped at footer (${preset.name})');

      // Right column: Server list (hide-fake-players) above Location (geoip-enabled).
      expect(geoRect.left, closeOrEqual(hideFakesRect.left, 2), reason: 'Location aligned in right column with Server list');
      expect(geoRect.top, greaterThan(hideFakesRect.bottom), reason: 'Location stands below Server list');
      expect(geoRect.bottom, lessThan(applyRect.top), reason: 'Location not clipped at footer (${preset.name})');
    });
  }

  test('Font cleaning deduplicates base families, strips style suffixes, filters internal/symbol fonts, and keeps A..Z', () {
    final raw = <String>[
      'ADMUI3Lg',
      'ADMUI3Sm',
      'Wingdings',
      'Wingdings 2',
      'Webdings',
      'Marlett',
      'Symbol',
      'HoloLens MDL2 Assets',
      'Segoe MDL2 Assets',
      'Segoe Fluent Icons',
      'MT Extra',
      'Bookshelf Symbol 7',
      'MS Reference Specialty',
      'Segoe UI Emoji',
      'Noto Color Emoji',
      'Bahnschrift',
      'Bahnschrift SemiBold Condensed',
      'Bahnschrift Light SemiCondensed',
      'Arial',
      'Arial Bold Italic',
      'Arial Narrow',
      'Arial Black',
      'Segoe UI',
      'Segoe UI Semibold',
      'Segoe UI Light',
      'Consolas',
      'Tahoma',
      'Verdana',
      for (var i = 0; i < 80; i++) 'CustomFont ${String.fromCharCode(65 + (i % 26))}${i.toString().padLeft(2, '0')}',
      'Zelda Sans Bold',
      'Zelda Sans',
    ];

    final choices = SettingsInterfaceTab.buildFontChoices(raw);
    expect(choices.first, '', reason: 'Default option stays first');
    expect(choices.sublist(1, 6), <String>['Segoe UI', 'Tahoma', 'Verdana', 'Arial', 'Consolas']);
    expect(choices, contains('Bahnschrift'));
    expect(choices, contains('Zelda Sans'));
    expect(choices.any((f) => f.contains('ADMUI')), isFalse);
    expect(choices.any((f) => f.contains('Wingdings')), isFalse);
    expect(choices.any((f) => f.contains('Webdings')), isFalse);
    expect(choices.any((f) => f == 'Marlett' || f == 'Symbol'), isFalse);
    expect(choices.any((f) => f.contains('HoloLens') || f.contains('MDL2') || f.contains('Fluent Icons')), isFalse);
    expect(choices.any((f) => f.contains('Bookshelf') || f == 'MT Extra' || f == 'MS Reference Specialty'), isFalse);
    expect(choices.any((f) => f.toLowerCase().contains('emoji')), isFalse);
    expect(choices.any((f) => f.contains('SemiBold') || f.contains('Condensed') || f.contains('Narrow')), isFalse);
    expect(choices.length, greaterThan(80), reason: 'No 60-item cap cutting off at D');
  });

  testWidgets('Font dropdown scrolls A..Z with visible scrollbar and ui.font updates main ServersWindow live', (t) async {
    final manyFonts = <String>[
      'Segoe UI',
      'Tahoma',
      'Arial',
      'Consolas',
      'Bahnschrift',
      'Bahnschrift SemiBold Condensed',
      'ADMUI3Sm',
      for (var code = 65; code <= 90; code++) ...<String>[
        '${String.fromCharCode(code)}Alpha Sans',
        '${String.fromCharCode(code)}Beta Mono',
      ],
    ];
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    final savedDesktop = DesktopPlatform.current;
    DesktopPlatform.current = _FakeDesktop(<String>[], fonts: manyFonts);
    addTearDown(() => DesktopPlatform.current = savedDesktop);

    // Cached textStyles stays identical when colour changes without font/preset/zoom change.
    final beforeStyle = ui.textStyles;
    ui.setTheme('reHLSW Bright');
    expect(identical(ui.textStyles, beforeStyle), isTrue);
    ui.setTheme('reHLSW Dark');

    await pumpApp(t, m, ui: ui, store: MemStore());

    // Open Settings via NavBar and open Font dropdown.
    await t.tap(find.descendant(of: find.byType(NavBar), matching: find.text('Settings')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey<String>('settings:font')));
    await t.pumpAndSettle();

    // Visible scrollbar in dropdown and Z-font reachable via scrolling.
    expect(find.byKey(const ValueKey<String>('menu-scrollbar')), findsOneWidget);
    expect(find.text('ADMUI3Sm'), findsNothing);
    expect(find.text('Bahnschrift SemiBold Condensed'), findsNothing);
    final zFont = find.text('ZBeta Mono');
    expect(zFont, findsOneWidget);
    await t.scrollUntilVisible(zFont, 200, scrollable: find.descendant(of: find.byType(Overlay), matching: find.byType(Scrollable)).last);
    await t.pumpAndSettle();
    await t.tap(zFont);
    await t.pumpAndSettle();

    // Font applies live to BOTH Settings and main ServersWindow (ServerList, Sidebar, NavBar).
    expect(ui.fontFamily, 'ZBeta Mono');
    expect(RehlswTheme.textOf(t.element(find.byType(ServerList))).body.fontFamily, 'ZBeta Mono');
    expect(RehlswTheme.textOf(t.element(find.byType(ServerList))).list.fontFamily, 'ZBeta Mono');
    expect(RehlswTheme.textOf(t.element(find.byType(ServersSidebar))).list.fontFamily, 'ZBeta Mono');
    expect(RehlswTheme.textOf(t.element(find.byType(NavBar))).body.fontFamily, 'ZBeta Mono');

    // Switching away from and back to Settings > Interface reuses cached default system fonts.
    final desk = DesktopPlatform.current as _FakeDesktop;
    final callsAfterFirstOpen = desk.fontCalls;
    expect(callsAfterFirstOpen, 1);
    await t.tap(find.byKey(const ValueKey<String>('settings-tab:masters')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('settings-tab:interfaceTab')));
    await t.pumpAndSettle();
    expect(desk.fontCalls, callsAfterFirstOpen);
    expect(RehlswTheme.textOf(t.element(find.byKey(const ValueKey<String>('settings-window')))).body.fontFamily, 'ZBeta Mono');
  });

  testWidgets('Master Servers uses checkbox for Steam feed (stores off) and renames blocklist label', (t) async {
    final s = plat.Settings();
    final ui = UiSettings(s);
    var saved = 0;
    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      saveNow: () => saved++,
      feedAuth: buildAppFeedAuth(
        kid: 'k1',
        hmacBase64: base64Encode(List<int>.generate(32, (i) => i + 1)),
        version: '1.1.0',
      ),
    );
    addTearDown(ctl.dispose);

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: SettingsWindow.defaultSize.width,
          height: SettingsWindow.defaultSize.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey<String>('settings-tab:masters')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('settings:master-game:steam:all')));
    await t.pumpAndSettle();

    expect(find.text('Use built-in Steam server feed'), findsOneWidget);
    expect(find.text('Use shared fake-server blocklist'), findsOneWidget);
    expect(find.textContaining('type off to disable'), findsNothing);
    expect(t.widget<SkinField>(find.byKey(const ValueKey<String>('settings:masters-feed-url'))).enabled, isTrue);

    // Unchecking disables the Feed URL field and stores 'off' in settings.json without showing 'off' in the field.
    await t.tap(find.byKey(const ValueKey<String>('settings:masters-feed-enabled')));
    await t.pumpAndSettle();
    expect(ctl.feedDisabled, isTrue);
    expect(s.get('masters.feedUrl'), 'off');
    expect(saved, 1);
    final disabledField = t.widget<SkinField>(find.byKey(const ValueKey<String>('settings:masters-feed-url')));
    expect(disabledField.enabled, isFalse);
    expect(disabledField.controller.text, isEmpty);

    // Re-checking re-enables the Feed URL field and restores default ('').
    await t.tap(find.byKey(const ValueKey<String>('settings:masters-feed-enabled')));
    await t.pumpAndSettle();
    expect(ctl.feedEnabled, isTrue);
    expect(s.get('masters.feedUrl'), '');
    expect(t.widget<SkinField>(find.byKey(const ValueKey<String>('settings:masters-feed-url'))).enabled, isTrue);
  });

  for (final skin in const <String>['reHLSW', '2003']) {
    testWidgets('Web Lite Settings previews Desktop-only tabs muted with DesktopAppNotice and resets defaults ($skin)', (t) async {
      final opened = <String>[];
      final prevOpen = openDesktopApp;
      openDesktopApp = opened.add;
      addTearDown(() => openDesktopApp = prevOpen);

      final fs = plat.MemFs()..write('/user/favorites.json', utf8.encode('{"lists":[]}'));
      final s = plat.Settings()
        ..set('ui.skin', skin)
        ..set('ui.density', 'large');
      final ui = UiSettings(s);
      var resetCalls = 0;
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: fs,
        userDir: '/user',
        onResetDefaults: () {
          resetCalls++;
          fs.deleteDir('/user');
          s.ini.clear();
          ui.notifyThemesChanged();
        },
      );
      addTearDown(ctl.dispose);

      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.pumpWidget(
        RehlswHost(
          colors: ui.colors,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}, webLite: true),
          ),
        ),
      );
      await t.pumpAndSettle();

      // Desktop-only tabs are shown muted in Web Lite.
      final mastersTab = find.byKey(const ValueKey<String>('settings-tab:masters'));
      final gamesTab = find.byKey(const ValueKey<String>('settings-tab:games'));
      expect(mastersTab, findsOneWidget);
      expect(gamesTab, findsOneWidget);
      if (skin == 'reHLSW') {
        final c = RehlswTheme.of(t.element(mastersTab));
        final icon = t.widget<SkinIcon>(find.descendant(of: mastersTab, matching: find.byType(SkinIcon)).first);
        expect(icon.color, c.textDisabled);
      } else {
        expect(t.widget<Tab2003>(mastersTab).muted, isTrue);
        expect(t.widget<Tab2003>(gamesTab).muted, isTrue);
      }

      // Clicking Master Servers shows DesktopAppNotice instead of the broken form.
      await t.tap(mastersTab);
      await t.pumpAndSettle();
      expect(find.byType(DesktopAppNotice), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings:masters-feed-url')), findsNothing);
      await t.tap(find.byKey(const ValueKey<String>('desktop-notice:download')));
      await t.pump();
      expect(opened, <String>[desktopAppUrl]);

      // Clicking Supported Games also shows DesktopAppNotice.
      await t.tap(gamesTab);
      await t.pumpAndSettle();
      expect(find.byType(DesktopAppNotice), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings:games-filter')), findsNothing);

      // Return to Interface tab and test Reset to defaults button + confirmation dialog.
      await t.tap(find.byKey(const ValueKey<String>('settings-tab:interfaceTab')));
      await t.pumpAndSettle();
      final resetBtn = find.byKey(const ValueKey<String>('settings:reset-defaults'));
      expect(resetBtn, findsOneWidget);

      await t.tap(resetBtn);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('reset-defaults:prompt')), findsOneWidget);

      // Cancel does not reset.
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pumpAndSettle();
      expect(resetCalls, 0);
      expect(fs.exists('/user/favorites.json'), isTrue);

      // Confirm resets storage and settings cleanly.
      await t.tap(resetBtn);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Reset')));
      await t.pumpAndSettle();
      expect(resetCalls, 1);
      expect(fs.exists('/user/favorites.json'), isFalse);
      expect(ctl.note, 'Settings reset to defaults.');
    });
  }

  test('SettingsController.applyMasters reports error when ProtectedStore.write fails', () {
    final settings = plat.Settings();
    final ui = UiSettings(settings);
    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      store: _FailingStore(),
    );
    addTearDown(ctl.dispose);
    final steamItem = ctl.filteredMasterGames.firstWhere((g) => g.isSteamAll);
    ctl.selectMasterGame(steamItem);
    ctl.applyMasters('0123456789ABCDEF0123456789ABCDEF');
    expect(ctl.noteError, isTrue);
    expect(ctl.note, contains('could not be saved'));
  });

  testWidgets('ScrollBar2003 does not throw when height is smaller than 52 px (track < 16)', (t) async {
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: classic2003Original,
          child: Center(
            child: SizedBox(
              width: 18,
              height: 44,
              child: ScrollBar2003(rows: 100, visible: 10, first: 0, onTo: (_) {}),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
  });

  test('fresh profile starts with empty sidebar until a game is picked', () {
    final m = model(net: FakeNet(), settings: plat.Settings());
    expect(m.sidebarGames, isEmpty);
    m.pickGame('Quake 3 Arena');
    expect(m.sidebarGames, ['Quake 3 Arena']);
    m.dispose();
  });

  test('Steam key hint fires when scanning a Steam game without a saved Steam Web API key', () async {
    const aoc = 'Age of Chivalry';
    final s = plat.Settings()
      ..set('ui.density', 'compact')
      ..setBool('srv.hideDead', false);
    final m = model(
      net: FakeNet(internet: {
        aoc: [rec('AoC 1', '198.51.100.1', 27015, game: aoc)],
      }),
      settings: s,
    );
    m.hasSteamKey = () => false;
    m.chooseGame(aoc);
    await pumpEventQueue();
    expect(m.steamKeyHint, ('ageofchivalry', 1));
    m.dispose();
  });

  test('quickAddSubmit selects the newly added server row', () async {
    final m = model(net: FakeNet(), settings: plat.Settings());
    m.setTab(ServersTab.lists);
    final ok = await m.quickAddSubmit('198.51.100.77:27960');
    expect(ok, isTrue);
    expect(m.selected?.address, '198.51.100.77:27960');
    m.dispose();
  });

  test('SettingsHost.openAtMasters notifies masterRequest when Settings is already open', () {
    final before = SettingsHost.masterRequest.value.$1;
    var opened = false;
    WindowViews.instance
      ..opened(999, 'settings')
      ..viewsAre(const [999]);
    try {
      SettingsHost.openAtMasters('steam:all', () => opened = true);
      expect(opened, isTrue);
      expect(SettingsHost.masterRequest.value.$1, before + 1);
      expect(SettingsHost.masterRequest.value.$2, 'steam:all');
    } finally {
      WindowViews.instance.viewsAre(const []);
    }
  });

  testWidgets('WindowKeys.setCtrl triggers on Ctrl+F only', (t) async {
    final keys = WindowKeys();
    var hits = 0;
    keys.setCtrl(LogicalKeyboardKey.keyF, () => hits++);
    final focus = FocusNode();
    await t.pumpWidget(
      Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: keys.handle,
        child: const SizedBox(width: 100, height: 100),
      ),
    );
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(hits, 0);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(hits, 1);
    focus.dispose();
  });

  testWidgets('Interface tab German buttons measure widths so Importieren... does not clip (Nr. 65)', (t) async {
    await t.runAsync(loadRealFonts);
    Lang.use('German', const <String, String>{
      'Customize theme...': 'Theme anpassen...',
      'Import...': 'Importieren...',
      'Check for updates': 'Nach Updates suchen',
      'Credits...': 'Mitwirkende...',
    });
    addTearDown(() => Lang.use('English', const <String, String>{}));
    final fs = plat.MemFs();
    final s = plat.Settings();
    final ui = UiSettings(s);
    final ctl = SettingsController(ui: ui, catalog: catalog, fs: fs, userDir: '/user');
    addTearDown(ctl.dispose);
    await t.pumpWidget(
      RehlswHost(
        colors: ui.colors,
        child: SizedBox(
          width: SettingsWindow.defaultSize.width,
          height: SettingsWindow.defaultSize.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final importBtn = find.byKey(const ValueKey<String>('settings:theme-import'));
    expect(importBtn, findsOneWidget);
    final text = t.renderObject<RenderParagraph>(find.descendant(of: importBtn, matching: find.byType(RichText)));
    expect(text.didExceedMaxLines, isFalse, reason: 'Importieren... must not clip with ellipsis');
  });

  testWidgets('Reset filters when switching games checkbox toggles and persists in Modern, 2003, and Web Lite', (t) async {
    for (final (skin, webLite) in const <(String, bool)>[
      ('reHLSW', false),
      ('2003', false),
      ('reHLSW', true),
      ('2003', true),
    ]) {
      final fs = plat.MemFs();
      final store = plat.SettingsStore(fs: fs, dir: '/user');
      final s = store.load();
      final ui = UiSettings(s)..setSkin(skin);
      final srv = ServersModel(catalog: catalog, net: FakeNet(), settings: s, fs: fs, userDir: '/user', save: store.saveNow);
      var saves = 0;
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: fs,
        userDir: '/user',
        servers: srv,
        saveNow: () {
          saves++;
          store.saveNow();
        },
      );
      addTearDown(() {
        ctl.dispose();
        srv.dispose();
      });

      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.binding.setSurfaceSize(Size(size.width + 40, size.height + 40));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        RehlswHost(
          colors: ui.colors,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}, webLite: webLite),
          ),
        ),
      );
      await t.pumpAndSettle();

      final toggle = find.byKey(const ValueKey<String>('settings:reset-filters-game-switch'));
      expect(toggle, findsOneWidget, reason: '$skin webLite=$webLite');
      expect(ctl.resetFiltersOnGameSwitch, isFalse);
      expect(srv.resetFiltersOnGameSwitch, isFalse);

      if (skin == '2003') {
        final winRect = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
        final toggleRect = t.getRect(toggle);
        expect(toggleRect.bottom, lessThanOrEqualTo(winRect.bottom - 38), reason: '2003 checkbox stays above bottom frame (webLite=$webLite)');
        if (!webLite) {
          final autoRect = t.getRect(find.byKey(const ValueKey<String>('settings:auto-refresh-seconds')));
          expect(toggleRect.top, greaterThanOrEqualTo(autoRect.bottom), reason: '2003 checkbox does not overlap auto-refresh');
        }
      } else {
        await t.ensureVisible(toggle);
        await t.pumpAndSettle();
      }

      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(ctl.resetFiltersOnGameSwitch, isTrue, reason: '$skin webLite=$webLite');
      expect(srv.resetFiltersOnGameSwitch, isTrue, reason: '$skin webLite=$webLite');
      expect(saves, greaterThan(0));
      expect(plat.SettingsStore(fs: fs, dir: '/user').load().getBool(ServersModel.resetFiltersOnGameSwitchKey, false), isTrue);

      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(ctl.resetFiltersOnGameSwitch, isFalse, reason: '$skin webLite=$webLite');
      expect(srv.resetFiltersOnGameSwitch, isFalse, reason: '$skin webLite=$webLite');
      expect(plat.SettingsStore(fs: fs, dir: '/user').load().getBool(ServersModel.resetFiltersOnGameSwitchKey, false), isFalse);

      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Interface tab fits without vertical scrolling across Compact, Default, Large, and text zoom in Modern', (t) async {
    await t.runAsync(loadRealFonts);
    addTearDown(() => NativeWindow.heightShift = 0);

    for (final (skin, preset, textStep) in const <(String, plat.SizePreset, int)>[
      ('reHLSW', plat.SizePreset.compact, 0),
      ('reHLSW', plat.SizePreset.normal, 0),
      ('reHLSW', plat.SizePreset.large, 0),
      ('reHLSW', plat.SizePreset.compact, 2),
      ('reHLSW', plat.SizePreset.normal, 2),
      ('reHLSW', plat.SizePreset.large, 2),
      ('reHLSW Retro', plat.SizePreset.normal, 0),
    ]) {
      NativeWindow.heightShift = 0;
      final s = plat.Settings()
        ..set('ui.skin', skin)
        ..set('ui.density', preset.name);
      final ui = UiSettings(s);
      if (textStep != 0) {
        ui.stepText(textStep);
      }
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      final size = SettingsWindow.visibleSizeFor(ui);
      await t.binding.setSurfaceSize(Size(size.width + 80, size.height + 80));
      addTearDown(() => t.binding.setSurfaceSize(null));

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: size.width,
                      height: size.height,
                      child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      final tag = '$skin ${preset.name} step=$textStep';
      final sv = t.widget<SingleChildScrollView>(
        find.descendant(of: find.byType(SettingsInterfaceTab), matching: find.byType(SingleChildScrollView)),
      );
      expect(sv.controller!.position.maxScrollExtent, 0.0, reason: 'Interface must not require scrolling ($tag)');

      final applyRect = t.getRect(find.byKey(const ValueKey<String>('settings:apply')));
      final resetRect = t.getRect(find.byKey(const ValueKey<String>('settings:reset-filters-game-switch')));
      final geoCountryRect = t.getRect(find.byKey(const ValueKey<String>('settings:filter-by-country')));
      expect(resetRect.bottom, lessThan(applyRect.top), reason: 'Left bottom row above footer ($tag)');
      expect(geoCountryRect.bottom, lessThan(applyRect.top), reason: 'Right bottom row above footer ($tag)');

      await t.pumpWidget(const SizedBox());
    }

    // German translation with new Option 1 labels still fits without scrolling at default size.
    Lang.use('German', const <String, String>{
      'General': 'Allgemein',
      'Behavior': 'Verhalten',
      'Start window': 'Startfenster',
      'Open rehlsw:// links': 'rehlsw://-Links \u00f6ffnen',
      'About reHLSW': '\u00dcber reHLSW',
      'Appearance': 'Aussehen',
      'Customize...': 'Anpassen...',
      'Window animations': 'Fensteranimationen',
      'Check for updates automatically': 'Automatisch nach Updates suchen',
      'Auto-refresh visible servers': 'Sichtbare Server automatisch aktualisieren',
      'Reset filters when switching games': 'Filter beim Spielwechsel zur\u00fccksetzen',
      'Close all windows when a game starts': 'Fenster beim Spielstart schlie\u00dfen',
      'Hide fake players': 'Fake-Spieler ausblenden',
      'Location': 'Standort',
      'Look up country and region': 'Land und Region ermitteln',
      'Split Europe into sub-regions': 'Europa in Unterregionen aufteilen',
      'Filter by country instead of region': 'Nach Land statt nach Region filtern',
    });
    addTearDown(() => Lang.use('English', const <String, String>{}));
    NativeWindow.heightShift = 0;
    final uiDe = UiSettings(plat.Settings());
    final ctlDe = SettingsController(ui: uiDe, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
    addTearDown(ctlDe.dispose);
    final sizeDe = SettingsWindow.visibleSizeFor(uiDe);
    await t.binding.setSurfaceSize(Size(sizeDe.width + 80, sizeDe.height + 80));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: uiDe,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => Center(
                  child: SizedBox(
                    width: sizeDe.width,
                    height: sizeDe.height,
                    child: SettingsWindow(ctl: ctlDe, iconOf: (_) => 'quake3', onClose: () {}),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final svDe = t.widget<SingleChildScrollView>(
      find.descendant(of: find.byType(SettingsInterfaceTab), matching: find.byType(SingleChildScrollView)),
    );
    expect(svDe.controller!.position.maxScrollExtent, 0.0, reason: 'German Interface fits without scrolling');
  });

  testWidgets('Interface tab fits comfortably in 2003 Classic without overlap', (t) async {
    await t.runAsync(loadRealFonts);
    addTearDown(() => NativeWindow.heightShift = 0);

    // 2003 Classic: bottom row (y=480) stays well clear of the page frame border and Apply/Close bar.
    NativeWindow.heightShift = 0;
    final ui2003 = UiSettings(plat.Settings()..set('ui.skin', '2003'));
    final ctl2003 = SettingsController(ui: ui2003, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
    addTearDown(ctl2003.dispose);
    final size2003 = SettingsWindow.visibleSizeFor(ui2003);
    await t.binding.setSurfaceSize(Size(size2003.width + 80, size2003.height + 80));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: ui2003,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => Center(
                  child: SizedBox(
                    width: size2003.width,
                    height: size2003.height,
                    child: SettingsWindow(ctl: ctl2003, iconOf: (_) => 'quake3', onClose: () {}),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final winRect = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
    final autoToggleRect = t.getRect(find.byKey(const ValueKey<String>('settings:auto-refresh-toggle')));
    final autoChoiceRect = t.getRect(find.byKey(const ValueKey<String>('settings:auto-refresh-seconds')));
    final resetRect = t.getRect(find.byKey(const ValueKey<String>('settings:reset-filters-game-switch')));
    final geoCountryRect = t.getRect(find.byKey(const ValueKey<String>('settings:filter-by-country')));
    final applyRect = t.getRect(find.byKey(const ValueKey<String>('settings:apply')));
    final frameBottom = winRect.bottom - 38;

    expect(resetRect.top, greaterThanOrEqualTo(autoToggleRect.bottom), reason: 'No overlap with auto-refresh checkbox');
    expect(resetRect.top, greaterThanOrEqualTo(autoChoiceRect.bottom), reason: 'No overlap with auto-refresh dropdown');
    expect(frameBottom - resetRect.bottom, greaterThanOrEqualTo(14), reason: 'Comfortable bottom margin above 2003 frame');
    expect(frameBottom - geoCountryRect.bottom, greaterThanOrEqualTo(14), reason: 'Comfortable right-column bottom margin');
    expect(resetRect.bottom, lessThan(applyRect.top), reason: 'Bottom row stays clear of Apply/Close bar');
  });

  testWidgets('Settings overlay clamps height on short viewports and scrolls cleanly instead of overflowing', (t) async {
    final m = model(net: q3Net());
    await pumpApp(t, m, ui: UiSettings(m.settings), store: MemStore(), size: const Size(700, 460));
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    final floating = t.getRect(find.byKey(const ValueKey<String>('settings-floating')));
    expect(floating.height, lessThanOrEqualTo(440), reason: 'Overlay clamps to short viewport height');
    expect(floating.bottom, lessThanOrEqualTo(460), reason: 'Overlay stays inside viewport');
    expect(t.takeException(), isNull);
  });

  testWidgets('Hide fake players setting defaults on, toggles in Modern & 2003 Settings (zoom 0 & +2), persists, and resets on resetToDefaults', (t) async {
    await t.runAsync(loadRealFonts);
    addTearDown(() => NativeWindow.heightShift = 0);
    final m = model(net: q3Net());
    addTearDown(m.dispose);
    final ui = UiSettings(m.settings);
    final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user', servers: m);
    addTearDown(ctl.dispose);

    expect(ctl.hideFakePlayers, isTrue);
    expect(m.hideFakePlayers, isTrue);

    // 1. Modern Settings: toggle OFF, verify persistence.
    final size = SettingsWindow.visibleSizeFor(ui);
    await t.binding.setSurfaceSize(Size(size.width + 40, size.height + 40));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();

    final toggle = find.byKey(const ValueKey<String>('settings:hide-fake-players'));
    expect(toggle, findsOneWidget);
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(ctl.hideFakePlayers, isFalse);
    expect(m.hideFakePlayers, isFalse);
    expect(m.settings.getBool(ServersModel.hideFakePlayersKey, true), isFalse);

    // 2. 2003 Classic Settings at zoom 0 and zoom +2: checkbox is visible, unclipped above frame bottom, and interactive.
    for (final (zoomStep, shift) in const <(int, double)>[(0, 1.0), (2, 7.0)]) {
      NativeWindow.heightShift = shift;
      m.settings.zoomStep = zoomStep;
      final ui2003 = UiSettings(m.settings)..setSkin('2003');
      final ctl2003 = SettingsController(ui: ui2003, catalog: catalog, fs: plat.MemFs(), userDir: '/user', servers: m);
      addTearDown(ctl2003.dispose);
      final size2003 = SettingsWindow.visibleSizeFor(ui2003);
      await t.binding.setSurfaceSize(Size(size2003.width + 80, size2003.height + 80));
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui2003,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: size2003.width,
                      height: size2003.height,
                      child: SettingsWindow(ctl: ctl2003, iconOf: (_) => 'quake3', onClose: () {}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final winRect = t.getRect(find.byKey(const ValueKey<String>('settings-window')));
      final resetRect = t.getRect(find.byKey(const ValueKey<String>('settings:reset-filters-game-switch')));
      final hideRect = t.getRect(find.byKey(const ValueKey<String>('settings:hide-fake-players')));
      final frameBottom = winRect.bottom - 38;
      expect(hideRect.top, greaterThanOrEqualTo(resetRect.bottom), reason: 'No overlap at zoomStep=$zoomStep');
      expect(frameBottom - hideRect.bottom, greaterThanOrEqualTo(10), reason: 'Unclipped above 2003 frame at zoomStep=$zoomStep');
      if (zoomStep == 0) {
        await t.tap(find.byKey(const ValueKey<String>('settings:hide-fake-players')));
        await t.pumpAndSettle();
        expect(m.hideFakePlayers, isTrue);
        await t.tap(find.byKey(const ValueKey<String>('settings:hide-fake-players')));
        await t.pumpAndSettle();
        expect(m.hideFakePlayers, isFalse);
      }
      await t.pumpWidget(const SizedBox());
    }

    // 3. Global resetToDefaults restores Hide fake players to true (including syncHideFakePlayers path).
    ctl.resetToDefaults();
    expect(ctl.hideFakePlayers, isTrue);
    expect(m.hideFakePlayers, isTrue);
    expect(ListRow.hideFakePlayersGlobal, isTrue);
  });

  testWidgets('General tab Option 1 renders cleanly across Dark, Light, High-Contrast, 2003, Web Lite, and EN/DE/EL/RU/HU at 1.0x..2.0x DPI', (t) async {
    await t.runAsync(loadRealFonts);
    Px.clearCache();
    final tmpLangDir = Directory.systemTemp.createTempSync('rehlsw-general-opt1');
    final langs = Lang.files(const plat.IoFs(), '../data', tmpLangDir.path);
    addTearDown(() {
      Lang.use('English', const <String, String>{});
      NativeWindow.heightShift = 0;
      if (tmpLangDir.existsSync()) {
        tmpLangDir.deleteSync(recursive: true);
      }
    });

    // Verify tab labels: General (Allgemein in German), Master Servers, Supported Games.
    expect(SettingsTab.shown.map((x) => x.label).toList(), const <String>['General', 'Master Servers', 'Supported Games']);

    final matrix = <(String skin, String theme, String locale, double dpi, bool webLite, int textStep)>[
      ('reHLSW', 'reHLSW Dark', 'English', 1.0, false, 0),
      ('reHLSW', 'reHLSW Bright', 'German', 1.0, false, 0),
      ('reHLSW', 'High Contrast', 'English', 1.0, false, 0),
      ('reHLSW', 'reHLSW Dark', 'Greek', 1.0, false, 0),
      ('reHLSW', 'reHLSW Dark', 'Russian', 1.5, false, 0),
      ('reHLSW', 'reHLSW Dark', 'Hungarian', 2.0, false, 0),
      ('reHLSW', 'reHLSW Dark', 'German', 1.0, true, 0),
      ('2003', '2003 Original', 'English', 1.0, false, 0),
      ('2003', '2003 Original', 'English', 1.0, false, plat.Settings().chatFont.range.max),
      ('2003', '2003 Original', 'German', 1.0, false, 0),
      ('2003', '2003 Original', 'Greek', 1.0, false, 0),
      ('2003', '2003 Original', 'Russian', 1.0, false, 0),
      ('2003', '2003 Original', 'Hungarian', 1.0, false, 0),
      ('2003', '2003 Original', 'German', 1.0, true, 0),
    ];

    for (final (skin, theme, locale, dpi, webLite, textStep) in matrix) {
      if (locale == 'English') {
        Lang.use('English', const <String, String>{});
      } else {
        await Lang.loadNow(langs, locale);
      }
      NativeWindow.heightShift = 0;
      final s = plat.Settings()
        ..set('ui.skin', skin)
        ..set('ui.theme', theme);
      final ui = UiSettings(s);
      if (textStep != 0) {
        ui.stepText(textStep);
      }
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      final size = SettingsWindow.visibleSizeFor(ui);
      await t.binding.setSurfaceSize(Size(size.width + 80, size.height + 80));
      addTearDown(() => t.binding.setSurfaceSize(null));

      await t.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(dpi)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Skin(
              ui: ui,
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => Center(
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}, webLite: webLite),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      final tag = '$skin/$theme/$locale/${dpi}x/web=$webLite/step=$textStep';
      expect(t.takeException(), isNull, reason: 'Zero overflow/exceptions ($tag)');
      expect(find.byKey(const ValueKey<String>('settings:hide-fake-players')), findsOneWidget, reason: tag);
      expect(find.byKey(const ValueKey<String>('settings:geoip-enabled')), findsOneWidget, reason: tag);
      expect(find.byKey(const ValueKey<String>('settings:smooth')), findsOneWidget, reason: tag);
      if (webLite) {
        expect(find.byKey(const ValueKey<String>('settings:reset-defaults')), findsOneWidget, reason: 'Web Lite footer reset ($tag)');
      }
      if (skin != '2003' && dpi == 1.0 && textStep == 0 && (locale == 'English' || locale == 'German')) {
        final sv = t.widget<SingleChildScrollView>(
          find.descendant(of: find.byType(SettingsInterfaceTab), matching: find.byType(SingleChildScrollView)),
        );
        expect(sv.controller!.position.maxScrollExtent, 0.0, reason: 'Zero scroll at default size ($tag)');
      }
      if (skin == '2003' && locale == 'English') {
        expect(size, SettingsWindow.size2003, reason: '2003 English keeps 560x570 ($tag)');
      }
      await t.pumpWidget(const SizedBox());
    }
  });
}

class _FailingStore implements ProtectedStore {
  @override
  String? read(String name) => null;
  @override
  bool write(String name, String value) => false;
  @override
  void remove(String name) {}
}

Matcher closeOrEqual(double value, double delta) => closeTo(value, delta);

class _FakeDesktop extends StubDesktopPlatform {
  _FakeDesktop(this.urls, {this.fonts = const <String>[]});
  final List<String> urls;
  final List<String> fonts;
  int fontCalls = 0;

  @override
  void openHttpsUrl(String url) => urls.add(url);

  @override
  Future<List<String>> fontFamilies() async {
    fontCalls++;
    return fonts;
  }
}

/// settings.json held by another program for good (13 S13a).
class _HeldFs extends plat.MemFs {
  @override
  Uint8List? read(String path, {int max = 1 << 30}) => path.endsWith('settings.json') ? null : super.read(path, max: max);
}
