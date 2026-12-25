// 03 rule 10: the Steam Web API key saved in Settings feeds the Internet lists: CoreNet builds its lists with it,
// else Valve lists would come from the community masters only.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/error_log.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/steam_key.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _RecordingDesktop extends StubDesktopPlatform {
  final List<String> opened = <String>[];
  @override
  void openHttpsUrl(String url) => opened.add(url);
}

void main() {
  tearDown(SteamKeySession.resetForTest);

  test('a saved key: the Valve list asks the Web API with it; no key: the API is not asked', () async {
    // a key is 32 hex characters (03 rule 48)
    for (final key in ['', '0123456789abcdef0123456789ABCDEF']) {
      final clock = FakeClock();
      final fake = FakeNetwork(clock)
        ..webAll = (url, h) => HttpAnswer(200, Uint8List.fromList(utf8.encode('{"response":{"servers":[]}}')));
      final net = CoreNet(QueryEnv(catalog: catalog, net: fake, clock: clock))..steamKey = () => key;
      await clock.run(() => net.scan(catalog.byKey('teamfortress2')!));
      final api = fake.asked.where((u) => u.startsWith('https://api.steampowered.com/')).toList();
      expect(api.isNotEmpty, key.isNotEmpty, reason: 'key "$key"');
      if (key.isNotEmpty) expect(api.every((u) => u.contains('key=$key')), isTrue);
    }
  });

  test('SteamKeySession validates 32-hex, supports session-only RAM mode, and redacts keys in ErrorLog', () {
    const valid = '0123456789abcdef0123456789ABCDEF';
    // Malformed REHLSW_STEAM_KEY is ignored instead of falsely treated as present.
    expect(SteamKeySession.resolve(environment: 'not-a-valid-key', saved: ''), '');
    expect(SteamKeySession.resolve(environment: '   ', saved: 'short'), '');

    // Session-only mode keeps key only in RAM and registers it in logRedactors.
    SteamKeySession.setSessionOnly(true, key: valid);
    expect(SteamKeySession.sessionOnly, isTrue);
    expect(SteamKeySession.resolve(environment: '', saved: ''), valid);
    expect(redactAll('bare key $valid and lower ${valid.toLowerCase()}'), 'bare key **** and lower ****');

    SteamKeySession.clearSession();
    expect(SteamKeySession.sessionOnly, isFalse);
    expect(SteamKeySession.resolve(environment: '', saved: ''), '');
    // Previously seen key remains redacted for the rest of the process.
    expect(redactAll('stale $valid'), 'stale ****');
  });

  test('SettingsController session-only mode never writes to disk and deletes previously saved disk key', () {
    const key = '0123456789abcdef0123456789ABCDEF';
    final store = MemStore();
    final ctl = SettingsController(
      ui: UiSettings(plat.Settings()),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      store: store,
      initialTab: SettingsTab.masters,
      masterGame: 'steam:all',
    );
    addTearDown(ctl.dispose);

    // Save to disk first.
    ctl.applyMasters(key);
    expect(store.read('steam.key'), key);

    // Enabling session-only deletes disk key and keeps it in RAM.
    ctl.setSteamKeySessionOnly(true, currentText: key);
    expect(store.read('steam.key'), isNull);
    expect(SteamKeySession.sessionOnly, isTrue);
    expect(SteamKeySession.sessionKey, key);
    expect(ctl.note, 'Steam Web API key kept in memory for this session only.');

    // Saving another key in session-only mode never touches disk.
    const key2 = 'FEDCBA9876543210FEDCBA9876543210';
    ctl.applyMasters(key2);
    expect(store.read('steam.key'), isNull);
    expect(SteamKeySession.sessionKey, key2);
    expect(ctl.note, 'Steam Web API key kept in memory for this session only.');

    // Clear key wipes both RAM and disk.
    ctl.clearSteamKey();
    expect(store.read('steam.key'), isNull);
    expect(SteamKeySession.sessionKey, '');
    expect(ctl.steamKeyText, '');
    expect(ctl.note, 'Steam Web API key cleared.');
  });

  testWidgets('Settings Steam panel resets Show/Hide on game switch, clears key, and opens Manage / revoke link', (t) async {
    const key = '0123456789abcdef0123456789ABCDEF';
    final store = MemStore()..write('steam.key', key);
    final desktop = _RecordingDesktop();
    final ctl = SettingsController(
      ui: UiSettings(plat.Settings()),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      store: store,
      desktop: desktop,
      initialTab: SettingsTab.masters,
      masterGame: 'steam:all',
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

    EditableText keyField() => t.widget<EditableText>(
      find.descendant(of: find.byKey(const ValueKey<String>('settings:masters-edit')), matching: find.byType(EditableText)),
    );

    expect(keyField().obscureText, isTrue);
    await t.tap(find.byKey(const ValueKey<String>('settings:masters-show-key')));
    await t.pumpAndSettle();
    expect(keyField().obscureText, isFalse);

    // Switching away to another game and back resets _showKey to false.
    final otherGame = ctl.filteredMasterGames[1];
    await t.tap(find.byKey(ValueKey<String>('settings:master-game:${otherGame.id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('settings:master-game:steam:all')));
    await t.pumpAndSettle();
    expect(keyField().obscureText, isTrue);

    // Manage / revoke key link opens Steam apikey page.
    await t.tap(find.byKey(const ValueKey<String>('settings:steam-apikey-revoke-link')));
    await t.pump();
    expect(desktop.opened, <String>['https://steamcommunity.com/dev/apikey']);

    // Session-only checkbox removes saved disk key and keeps RAM key.
    await t.tap(find.byKey(const ValueKey<String>('settings:masters-session-only')));
    await t.pumpAndSettle();
    expect(store.read('steam.key'), isNull);
    expect(SteamKeySession.sessionKey, key);

    // Clear key button clears both field and RAM/disk.
    await t.ensureVisible(find.byKey(const ValueKey<String>('settings:masters-clear-key')));
    await t.tap(find.byKey(const ValueKey<String>('settings:masters-clear-key')));
    await t.pumpAndSettle();
    expect(keyField().controller.text, '');
    expect(SteamKeySession.sessionKey, '');
    expect(store.read('steam.key'), isNull);
  });
}
