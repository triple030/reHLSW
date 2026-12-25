import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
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
}
