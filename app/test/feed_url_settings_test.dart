import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/feed_auth.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  test('masters.feedUrl persists via SettingsStore and feedUrlFrom respects precedence and security rules', () {
    final fs = plat.MemFs();
    final store = plat.SettingsStore(fs: fs, dir: '/user', errorLine: fail);
    final s = store.load();
    expect(s.get('masters.feedUrl'), '');
    expect(plat.keyDef('masters.feedUrl')?.kind, plat.KeyKind.text);

    s.set('masters.feedUrl', 'https://lists.example.org/v1');
    store.saveNow();

    final reloaded = plat.SettingsStore(fs: fs, dir: '/user', errorLine: fail).load();
    expect(reloaded.get('masters.feedUrl'), 'https://lists.example.org/v1');

    expect(feedUrlFrom('', ''), defaultSteamFeedUrl);
    expect(feedUrlFrom('off', 'https://saved.example.org/v1'), '');
    expect(feedUrlFrom('', 'off'), '');
    expect(feedUrlFrom('', 'none'), '');
    expect(feedUrlFrom('https://env.example.org/v1/', 'https://saved.example.org/v1'), 'https://env.example.org/v1');
    expect(feedUrlFrom('', 'https://saved.example.org/v1/'), 'https://saved.example.org/v1');
    expect(feedUrlFrom('http://insecure.example.org/v1', 'https://saved.example.org/v1'), 'https://saved.example.org/v1');
    expect(feedUrlFrom('https://127.0.0.1/v1', 'https://localhost/v1'), defaultSteamFeedUrl);
  });

  for (final skin in const <String>['reHLSW', '2003']) {
    testWidgets('Settings > Master Servers > Steam persists and validates Feed URL ($skin)', (t) async {
      final fs = plat.MemFs();
      final settingsStore = plat.SettingsStore(fs: fs, dir: '/user', errorLine: fail);
      final ui = UiSettings(settingsStore.current)..setSkin(skin);
      final testedFeeds = <String>[];

      SettingsController makeCtl() => SettingsController(
            ui: ui,
            catalog: catalog,
            fs: fs,
            userDir: '/user',
            saveNow: settingsStore.saveNow,
            feedAuth: buildAppFeedAuth(
              kid: 'k1',
              hmacBase64: base64Encode(List<int>.generate(32, (i) => i + 1)),
              version: '1.1.0',
            ),
            initialTab: SettingsTab.masters,
            masterGame: 'steam:all',
            testFeedUrlFn: (u) async {
              testedFeeds.add(u);
              return const MasterProbeResult(
                master: 'lists.example.org',
                ip: '93.184.216.34',
                port: 443,
                ok: true,
                count: 57,
                ms: 42,
                note: 'Feed ready (57 games)',
                showCount: false,
              );
            },
          );

      final ctl = makeCtl();
      addTearDown(ctl.dispose);
      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.binding.setSurfaceSize(Size(size.width + 40, size.height + 40));
      addTearDown(() => t.binding.setSurfaceSize(null));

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

      final feedField = find.descendant(
        of: find.byKey(const ValueKey<String>('settings:masters-feed-url')),
        matching: find.byType(EditableText),
      );
      expect(feedField, findsOneWidget);
      expect(ctl.usingDefaultFeed, isTrue);
      expect(ctl.remoteBanlist, isTrue);

      // Check connection with empty Feed URL tests the built-in default feed.
      final testBtn = find.byKey(const ValueKey<String>('settings:masters-test'));
      await t.ensureVisible(testBtn);
      await t.tap(testBtn);
      await t.pumpAndSettle();
      expect(testedFeeds, [defaultSteamFeedUrl]);
      expect(ctl.masterLog.any((l) => l.contains('[OK]') && l.contains('57 games')), isTrue);
      testedFeeds.clear();

      // Shared remote fake-server list checkbox persists immediately.
      final remoteCheck = find.byKey(const ValueKey<String>('settings:masters-remote-banlist'));
      await t.ensureVisible(remoteCheck);
      await t.tap(remoteCheck);
      await t.pump();
      expect(ctl.remoteBanlist, isFalse);
      expect(settingsStore.current.getBool('masters.remoteBanlist', true), isFalse);
      await t.tap(remoteCheck);
      await t.pump();
      expect(ctl.remoteBanlist, isTrue);

      // Invalid http:// URL rejected.
      await t.ensureVisible(feedField);
      await t.enterText(feedField, 'http://lists.example.org/v1');
      final applyBtn = find.byKey(const ValueKey<String>('settings:masters-apply'));
      await t.ensureVisible(applyBtn);
      await t.tap(applyBtn);
      await t.pump();
      expect(ctl.note, 'Feed URL must be a valid https:// address.');
      expect(ctl.noteError, isTrue);
      expect(settingsStore.current.get('masters.feedUrl'), '');

      // Valid https:// URL saved and persisted.
      await t.ensureVisible(feedField);
      await t.enterText(feedField, 'https://lists.example.org/v1/');
      await t.ensureVisible(applyBtn);
      await t.tap(applyBtn);
      await t.pump();
      expect(ctl.note, 'Feed URL saved.');
      expect(ctl.noteError, isFalse);
      expect(settingsStore.current.get('masters.feedUrl'), 'https://lists.example.org/v1');

      // Check connection tests the custom feed URL.
      await t.ensureVisible(testBtn);
      await t.tap(testBtn);
      await t.pumpAndSettle();
      expect(testedFeeds, ['https://lists.example.org/v1']);
      expect(ctl.masterLog.any((l) => l.contains('[OK]') && l.contains('57 games')), isTrue);

      // Typing off disables the built-in feed.
      await t.ensureVisible(feedField);
      await t.enterText(feedField, 'off');
      await t.ensureVisible(applyBtn);
      await t.tap(applyBtn);
      await t.pump();
      expect(ctl.note, 'Feed URL saved.');
      expect(ctl.feedDisabled, isTrue);
      expect(settingsStore.current.get('masters.feedUrl'), 'off');

      // Re-enabling the feed checkbox unlocks the field; clearing feed URL restores built-in default.
      final feedEnabledCheck = find.byKey(const ValueKey<String>('settings:masters-feed-enabled'));
      await t.ensureVisible(feedEnabledCheck);
      await t.tap(feedEnabledCheck);
      await t.pump();
      expect(ctl.feedDisabled, isFalse);
      await t.ensureVisible(feedField);
      await t.enterText(feedField, '');
      await t.ensureVisible(applyBtn);
      await t.tap(applyBtn);
      await t.pump();
      expect(ctl.note, 'Feed URL cleared.');
      expect(ctl.usingDefaultFeed, isTrue);
      expect(settingsStore.current.get('masters.feedUrl'), '');
    });
  }

  testWidgets('unsigned desktop ServersWindow reports hasFeedUrl false for official default and true for custom URL', (t) async {
    final s = plat.Settings()..set('ui.density', 'compact');
    final m = model(net: FakeNet(), settings: s);
    addTearDown(m.dispose);

    await pumpApp(t, m, ui: UiSettings(s), size: const Size(1200, 800));
    expect(m.hasFeedUrl(), isFalse, reason: 'unsigned desktop self-build must report hasFeedUrl == false for official default URL');

    s.set('masters.feedUrl', 'https://lists.example.org/v1');
    expect(m.hasFeedUrl(), isTrue, reason: 'custom non-official HTTPS feed URL remains active on unsigned self-build');

    s.set('masters.feedUrl', 'off');
    expect(m.hasFeedUrl(), isFalse);
  });

  test('non-Steam feed source visibility follows hasFeedUrl instead of raw masters.feedUrl setting', () {
    final cod4 = catalog.byKey('callofduty4')!;
    final net = FakeNet()..feedGames = <String>{'callofduty4'};
    final s = plat.Settings();
    final m = model(net: net, settings: s);
    addTearDown(m.dispose);

    // Unsigned desktop self-build or REHLSW_STEAM_FEED_URL=off: setting is empty, hasFeedUrl is false.
    m.hasFeedUrl = () => false;
    expect(m.sourcesOf(cod4.name), isNot(contains('reHLSW Master')));

    // Env override (REHLSW_STEAM_FEED_URL=https://...) remains active even when saved setting is 'off'.
    s.set('masters.feedUrl', 'off');
    m.hasFeedUrl = () => true;
    expect(m.sourcesOf(cod4.name), contains('reHLSW Master'));
  });

  test('applyMasters skips auto-rescan when clearing custom feed URL on unsigned desktop build, and rescans when signed', () async {
    final cs = catalog.byKey('counterstrike16')!.name;
    final net = FakeNet(internet: {cs: [rec('CS16', '198.51.100.21', 27015, game: cs)]});
    final unsignedSettings = plat.Settings()..set('masters.feedUrl', '');
    final m = model(net: net, settings: unsignedSettings);
    addTearDown(m.dispose);
    m.setTab(ServersTab.internet);
    m.chooseGame(cs);
    await pumpEventQueue();

    final unsignedCtl = SettingsController(
      ui: UiSettings(unsignedSettings),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      store: MemStore(),
      servers: m,
      feedAuth: FeedAuth.unconfigured(appVersion: '1.1.0'),
      masterGame: 'steam:all',
    );
    addTearDown(unsignedCtl.dispose);

    final beforeCustom = net.scans;
    unsignedCtl.applyMasters('', feedUrl: 'https://lists.example.org/v1');
    await pumpEventQueue();
    expect(net.scans, beforeCustom + 1, reason: 'saving a custom feed URL triggers auto-rescan on unsigned build');

    final beforeClearUnsigned = net.scans;
    unsignedCtl.applyMasters('', feedUrl: '');
    await pumpEventQueue();
    expect(net.scans, beforeClearUnsigned, reason: 'clearing custom feed URL to unsigned official default must not trigger auto-rescan');

    // Signed desktop build: clearing custom feed URL falls back to signed official feed and auto-rescans.
    final signedSettings = plat.Settings()..set('masters.feedUrl', 'https://lists.example.org/v1');
    final signedNet = FakeNet(internet: {cs: [rec('CS16', '198.51.100.22', 27015, game: cs)]});
    final signedModel = model(net: signedNet, settings: signedSettings);
    addTearDown(signedModel.dispose);
    signedModel.setTab(ServersTab.internet);
    signedModel.chooseGame(cs);
    await pumpEventQueue();

    final signedCtl = SettingsController(
      ui: UiSettings(signedSettings),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      store: MemStore(),
      servers: signedModel,
      feedAuth: buildAppFeedAuth(
        kid: 'k1',
        hmacBase64: base64Encode(List<int>.generate(32, (i) => i + 1)),
        version: '1.1.0',
      ),
      masterGame: 'steam:all',
    );
    addTearDown(signedCtl.dispose);

    final beforeClearSigned = signedNet.scans;
    signedCtl.applyMasters('', feedUrl: '');
    await pumpEventQueue();
    expect(signedNet.scans, beforeClearSigned + 1, reason: 'clearing custom feed URL on signed build rescans via official feed');
  });

  testWidgets('unsigned desktop self-build reports built-in feed unavailable in Settings > Master Servers', (t) async {
    final fs = plat.MemFs();
    final settingsStore = plat.SettingsStore(fs: fs, dir: '/user', errorLine: fail);
    final ui = UiSettings(settingsStore.current);
    final testedFeeds = <String>[];
    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: fs,
      userDir: '/user',
      saveNow: settingsStore.saveNow,
      feedAuth: FeedAuth.unconfigured(appVersion: '1.1.0'),
      initialTab: SettingsTab.masters,
      masterGame: 'steam:all',
      testFeedUrlFn: (u) async {
        testedFeeds.add(u);
        return const MasterProbeResult(
          master: 'lists.example.org',
          ip: '93.184.216.34',
          port: 443,
          ok: true,
          count: 57,
          ms: 42,
          note: 'Feed ready (57 games)',
          showCount: false,
        );
      },
    );
    addTearDown(ctl.dispose);
    const size = SettingsWindow.defaultSize;
    await t.binding.setSurfaceSize(Size(size.width + 40, size.height + 40));
    addTearDown(() => t.binding.setSurfaceSize(null));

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

    expect(ctl.hasBuiltInFeed, isFalse);
    expect(ctl.usingDefaultFeed, isFalse);
    expect(find.text('Use custom Steam server feed'), findsOneWidget);
    expect(find.text('Built-in feed active (leave empty for default).'), findsNothing);
    expect(
      find.text('Built-in feed is unavailable in self-builds. Add a Steam Web API key or custom feed URL.'),
      findsOneWidget,
    );

    // Clicking Check connection without key or custom URL must not probe the official default feed.
    final testBtn = find.byKey(const ValueKey<String>('settings:masters-test'));
    await t.ensureVisible(testBtn);
    await t.tap(testBtn);
    await t.pumpAndSettle();
    expect(testedFeeds, isEmpty);
  });
}
