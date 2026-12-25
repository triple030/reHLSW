// The web version in a real browser: flutter test --platform chrome test/web_browser_test.dart
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop_platform.dart' show PickRefused;
import 'package:rehlsw/core/desktop_web.dart';
import 'package:rehlsw/core/geo_service.dart';
import 'package:rehlsw/core/host_caps.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main_web.dart';
import 'package:rehlsw/ui/classic/pixel_parts.dart' show AppActive;
import 'package:rehlsw/ui/home/about_windows.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/export_dialog.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show ListFiles, showAddServer;
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw/ui/servers/tablet_servers_shell.dart' show TabletServersShell;
import 'package:rehlsw/ui/widgets/desktop_app.dart';
import 'package:rehlsw/ui/widgets/field.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw/web/browser.dart';
import 'package:rehlsw/web/web_fetch.dart';
import 'package:rehlsw/web/web_fs.dart';
import 'package:rehlsw/web/web_net.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

/// Storage that starts working and later rejects all writes (e.g. quota exhaustion).
class _FailingWriteStorage extends BrowserStorage {
  _FailingWriteStorage(super.prefix);

  bool failWrites = false;

  @override
  bool write(String name, String value) => failWrites ? false : super.write(name, value);
}

/// The storage of a browser that refuses it.
class _RefusedStorage extends BrowserStorage {
  const _RefusedStorage() : super('rehlsw-refused:');

  @override
  Map<String, String>? readAll() => null;

  @override
  bool write(String name, String value) => false;
}

JSObject _event(String constructor, String type, [JSObject? init]) => globalContext.getProperty<JSFunction>(constructor.toJS).callAsConstructor<JSObject>(type.toJS, init);

/// Sends the event [type] to [target].
void _tell(JSObject target, String type) => target.callMethod<JSAny?>('dispatchEvent'.toJS, _event('Event', type));

/// The event the browser sends when another tab wrote [key] ([value] null: removed; both null: cleared).
void _otherTab(String? key, String? value) {
  // the storage is one for all tabs: it has the value before the event comes
  final kept = globalContext.getProperty<JSObject>('localStorage'.toJS);
  if (key == null) {
    kept.callMethod<JSAny?>('clear'.toJS);
  } else if (value == null) {
    kept.callMethod<JSAny?>('removeItem'.toJS, key.toJS);
  } else {
    kept.callMethod<JSAny?>('setItem'.toJS, key.toJS, value.toJS);
  }
  globalContext.callMethod<JSAny?>(
    'dispatchEvent'.toJS,
    _event(
      'StorageEvent',
      'storage',
      JSObject()
        ..['key'] = key?.toJS
        ..['newValue'] = value?.toJS,
    ),
  );
}

/// The file inputs in the page.
List<JSObject> _inputs() {
  final document = globalContext.getProperty<JSObject>('document'.toJS);
  final all = document.callMethod<JSObject>('querySelectorAll'.toJS, 'input[type=file]'.toJS);
  return <JSObject>[for (var i = 0; i < (all['length'] as JSNumber).toDartInt; i++) all.getProperty<JSObject>(i.toJS)];
}

/// Puts a file of [size] bytes into [input], as the dialog of the browser does.
void _choose(JSObject input, String name, int size) {
  final file = globalContext
      .getProperty<JSFunction>('File'.toJS)
      .callAsConstructor<JSObject>(<JSAny>[Uint8List(size).toJS].toJS, name.toJS);
  final data = globalContext.getProperty<JSFunction>('DataTransfer'.toJS).callAsConstructor<JSObject>();
  data.getProperty<JSObject>('items'.toJS).callMethod<JSAny?>('add'.toJS, file);
  input['files'] = data['files'];
  _tell(input, 'change');
}

const Map<String, String> _games = <String, String>{
  'games/index.yml': 'files:\n  - cs.yml\n  - quake.yml\n  - xonotic.yml\n  - wardogs.yml\n',
  'games/wardogs.yml': 'games:\n  wardogs:\n    title: WARDOGS\n    masters: "wardogs:https://api.example.org/v1/snapshot"\n',
  'games/cs.yml':
      'games:\n  counterstrike16:\n    title: Counter-Strike 1.6\n    steam: 10\n    query:\n      family: goldsrc\n    masters: valve:appid=10\n'
      '    folders: cstrike\n',
  'games/quake.yml': 'games:\n  quake3:\n    title: Quake 3 Arena\n    query:\n      family: quake3\n    masters: q3:master.example.org:27950\n',
  'games/xonotic.yml': 'games:\n  xonotic:\n    title: Xonotic\n    query:\n      family: q3\n    masters: dp:dpmaster.deathmask.net/27950/Xonotic 3\n',
};

void main() {
  const storage = BrowserStorage('rehlsw-test:');
  final now = DateTime.utc(2026, 12, 24);

  setUp(() {
    for (final name in (storage.readAll() ?? const <String, String>{}).keys) {
      storage.remove(name);
    }
  });

  test('files of the user come back after a reload, other files do not', () {
    WebFs('user', storage: storage)
      ..writeAtomic('user/settings.json', utf8.encode('{"a":1}'))
      ..write('user/bytes.bin', <int>[0xFF, 0x00, 0xFE])
      ..write('user/servers.cache.json', utf8.encode('[]'))
      ..write('elsewhere/x.txt', utf8.encode('x'));
    final again = WebFs('user', storage: storage);
    expect(again.blocked, isFalse);
    expect(utf8.decode(again.read('user/settings.json')!), '{"a":1}');
    expect(again.read('user/bytes.bin'), <int>[0xFF, 0x00, 0xFE]);
    expect((again.exists('user/servers.cache.json'), again.exists('elsewhere/x.txt')), (false, false));
    again.delete('user/settings.json');
    expect(WebFs('user', storage: storage).exists('user/settings.json'), isFalse);
  });

  test('a full storage is refused, not thrown away silently', () {
    final fs = WebFs('user', storage: storage);
    expect(() => fs.write('user/big.txt', Uint8List(12 * 1024 * 1024)..fillRange(0, 12 * 1024 * 1024, 65)), throwsA(isA<plat.FsError>()));
  });

  test('what another tab writes, removes or clears is taken over', () {
    final fs = WebFs('user', storage: storage)
      ..write('user/favorites.json', utf8.encode('old'))
      ..write('user/servers.cache.json', utf8.encode('[]'));
    addTearDown(fs.close);
    String? textOf(String path) => fs.exists(path) ? utf8.decode(fs.read(path)!) : null;
    _otherTab('rehlsw-test:favorites.json', 'new');
    _otherTab('rehlsw-test:servers.cache.json', 'theirs');
    _otherTab('someone-else:x', 'x');
    expect((textOf('user/favorites.json'), textOf('user/servers.cache.json')), ('new', '[]'));
    _otherTab('rehlsw-test:favorites.json', null);
    expect(textOf('user/favorites.json'), isNull);
    fs.write('user/favorites.json', utf8.encode('again'));
    _otherTab(null, null);
    expect((textOf('user/favorites.json'), textOf('user/servers.cache.json')), (null, '[]'));
  });

  test('a write the storage does not take leaves the file as it was', () {
    final flaky = _FailingWriteStorage('rehlsw-test:');
    final fs = WebFs('user', storage: flaky)..write('user/favorites.json', utf8.encode('old'));
    addTearDown(fs.close);
    expect(() => fs.write('user/favorites.json', Uint8List(12 * 1024 * 1024)..fillRange(0, 12 * 1024 * 1024, 65)), throwsA(isA<plat.FsError>()));
    expect(utf8.decode(fs.read('user/favorites.json')!), 'old');
    expect(utf8.decode(WebFs('user', storage: flaky).read('user/favorites.json')!), 'old');
    // Even if every subsequent storage write fails, the existing in-memory entry stays intact.
    flaky.failWrites = true;
    expect(() => fs.write('user/favorites.json', utf8.encode('new')), throwsA(isA<plat.FsError>()));
    expect(utf8.decode(fs.files['user/favorites.json']!), 'old');
  });

  test('entries with a name that is no file below the folder are not read', () {
    _otherTab('rehlsw-test:../x.txt', 'x');
    _otherTab('rehlsw-test:settings.json', '{}');
    final fs = WebFs('user', storage: storage);
    addTearDown(fs.close);
    expect(fs.files.keys, <String>['user/settings.json']);
  });

  test('two tabs change different settings: both stay, and the first one follows', () {
    plat.SettingsStore tab() {
      final fs = WebFs('user', storage: storage);
      addTearDown(fs.close);
      final store = plat.SettingsStore(fs: fs, dir: 'user', errorLine: (_) {})..load();
      fs.onOtherTab = (path) {
        if (path == store.path) {
          store.takeOver();
        }
      };
      return store;
    }

    final a = tab(), b = tab();
    a.current.set('ui.skin', '2003');
    a.saveNow();
    b.current.set('srv.tab', '1');
    b.saveNow();
    _otherTab('rehlsw-test:settings.json', storage.read('settings.json'));
    expect((a.current.get('srv.tab'), b.current.get('ui.skin')), ('1', '2003'));
    expect(storage.read('settings.json'), allOf(contains('2003'), contains('srv.tab')));
  });

  test('another tab deleting or clearing storage notifies listeners and resets settings', () {
    final fs = WebFs('user', storage: storage);
    addTearDown(fs.close);
    final notified = <String>[];
    final store = plat.SettingsStore(fs: fs, dir: 'user', errorLine: (_) {})..load();
    fs.onOtherTab = (path) {
      notified.add(path);
      if (path == store.path) {
        store.takeOver(resetIfMissing: true);
      }
    };
    store.current.set('ui.skin', '2003');
    store.saveNow();
    store.current.set('srv.tab', '2');
    store.saveSoon();
    expect(store.pending, isTrue);

    _otherTab('rehlsw-test:settings.json', null);
    expect(notified, contains('user/settings.json'));
    expect(store.pending, isFalse);
    expect(store.current.ini, isEmpty);

    notified.clear();
    fs.write('user/favorites.json', utf8.encode('x'));
    _otherTab(null, null);
    expect(notified, contains('user/favorites.json'));
  });

  test('gzip is unpacked by the browser, up to the cap', () async {
    // gzip of ten bytes 'a'
    final packed = base64Decode('H4sIAAAAAAAC/0tMhAEA8M0RTAoAAAA=');
    expect(await webGunzip(packed, maxBytes: 10), utf8.encode('a' * 10));
    expect(await webGunzip(packed, maxBytes: 9), isNull);
    expect(await webGunzip(Uint8List.fromList(<int>[1, 2, 3]), maxBytes: 100), isNull);
  });

  test('a refused storage keeps files for the visit and says that they are not kept', () {
    final fs = WebFs('user', storage: const _RefusedStorage());
    addTearDown(fs.close);
    expect(fs.blocked, isTrue);
    expect(() => fs.writeAtomic('user/favorites.json', utf8.encode('mine')), throwsA(isA<plat.FsError>()));
    expect(utf8.decode(fs.read('user/favorites.json')!), 'mine');
    fs.write('user/servers.cache.json', utf8.encode('[]'));
    final said = <bool>[];
    plat.SettingsStore(fs: fs, dir: 'user', errorLine: (_) {})
      ..load()
      ..onSaved = said.add
      ..saveNow();
    expect(said, <bool>[false]);
  });

  group('a file the user picks', () {
    tearDown(pickedFiles.clear);

    test('is read once the input has it, under a plain name, and the input goes', () async {
      final asked = pickFile(accept: '.txt,.csv');
      final input = _inputs().single;
      expect((input['accept'] as JSString).toDart, '.txt,.csv');
      _choose(input, r'..\my list.txt', 5);
      final path = await asked;
      expect(path, r'picked/.._my list.txt');
      expect(pickedFiles[path]?.length, 5);
      expect(_inputs(), isEmpty);
      const WebDesktopPlatform().forgetPicked(path!);
      expect(pickedFiles, isEmpty);
    });

    test('called off via cancel, and falls back to focus only when cancel is unsupported', () async {
      addTearDown(() => supportsInputCancel = null);
      final asked = pickFile();
      _tell(_inputs().single, 'cancel');
      expect(await asked, isNull);
      expect(_inputs(), isEmpty);

      supportsInputCancel = (_) => false;
      final again = pickFile();
      expect(_inputs().length, 1);
      _tell(globalContext, 'focus');
      expect(await again, isNull);
      expect(_inputs(), isEmpty);
    });

    test('is refused with a message when it is too large', () async {
      final asked = const WebDesktopPlatform().pickOpenFile('Import a list', filter: 'Lists\u0000*.txt\u0000');
      _choose(_inputs().single, 'big.txt', pickMaxMb * 1024 * 1024 + 1);
      await expectLater(asked, throwsA(isA<PickRefused>().having((e) => e.message, 'message', 'The file is larger than 32 MB.')));
      expect(pickedFiles, isEmpty);
    });
  });

  test('the texts of the page are set in the font it brings along', () {
    expect(UiSettings.memory().textStyles.list.fontFamily, 'Roboto');
    expect((UiSettings.memory()..setFontFamily('Verdana')).textStyles.list.fontFamily, 'Verdana');
  });

  test('country data that did not come is asked for again', () async {
    final geo = GeoService();
    await geo.ensureLoaded(syncGlobalHook: false);
    expect((geo.isLoaded, geo.hasDatabase), (false, false));
  });

  test('a language that did not come leaves the entries of the user, whatever the case of its key', () async {
    Lang.remoteNames = const <String, String>{'German': 'Deutsch'};
    addTearDown(() {
      Lang.remoteNames = const <String, String>{};
      Lang.use('English', const <String, String>{});
    });
    final fs = plat.MemFs()..write('user/lang/German.txt', utf8.encode('Settings => Meine Einstellungen\n'));
    await Lang.loadNow(Lang.files(fs, '', 'user'), 'german');
    expect((Lang.key, Lang.tr('Settings')), ('German', 'Meine Einstellungen'));
    await Lang.loadNow(Lang.files(fs, '', 'user'), 'english');
    expect((Lang.key, Lang.tr('Settings')), ('English', 'Settings'));
  });

  late FakeNetwork net;
  late UiSettings ui;

  Future<ServersModel> pumpApp(WidgetTester t, {Size size = const Size(1280, 800), String address = '', Map<String, String> saved = const <String, String>{}}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final clock = FakeClock();
    net = FakeNetwork(clock);
    final catalog = Catalog.build(MapCatalogFiles(_games));
    final cs = catalog.byKey('counterstrike16')!;
    net.webAll = (_, _) => HttpAnswer(
      200,
      Uint8List.fromList(
        utf8.encode(
          encodeStaticFeedJson(
            gameKey: cs.key,
            updated: now,
            rows: <ServerRecord>[
              for (var i = 1; i <= 3; i++)
                ServerRecord(name: 'Dust $i', game: cs.name, players: i, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.$i', port: 27015, folder: 'cstrike', appId: 10),
            ],
          ),
        ),
      ),
    );
    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final fs = WebFs('user', storage: storage);
    addTearDown(fs.close);
    final store = plat.SettingsStore(fs: fs, dir: 'user')..load();
    saved.forEach(store.current.set);
    ui = UiSettings(store.current);
    final model = ServersModel(
      catalog: catalog,
      net: WebNet(env, feedUrl: () => 'https://lists.example.org/v1', remoteBanlistEnabled: () => false, feed: StaticFeed(env, wallNow: () => now)),
      settings: store.current,
      fs: fs,
      userDir: 'user',
    );
    pickAskedGame(model, Uri.parse('https://web.example.org/$address'));
    await t.pumpWidget(RehlswWebApp(ui: ui, model: model));
    await t.pump(const Duration(seconds: 1));
    return model;
  }

  Finder key(String k) => find.byKey(ValueKey<String>(k));

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> end(WidgetTester t, ServersModel m) async {
    await t.pumpWidget(const SizedBox());
    m.dispose();
    // Advance past webFetch's 60 s asset timeout (GeoService.ensureLoaded) so no FakeAsync timer stays pending.
    await t.pump(const Duration(seconds: 65));
    await t.pump();
  }

  testWidgets('the Servers window lists a Steam game out of the feed', (t) async {
    final m = await pumpApp(t);
    m
      ..setTab(ServersTab.internet)
      ..pickGame('Counter-Strike 1.6');
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    if (m.view.isEmpty) {
      unawaited(m.refreshAll());
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }
    expect(t.takeException(), isNull);
    expect(find.byType(ServersWindow), findsOneWidget);
    expect([for (final r in m.view) (r.rec.name, r.online)], unorderedEquals(<(String, bool)>[('Dust 1', true), ('Dust 2', true), ('Dust 3', true)]));
    expect((hostHasGames, hostHasLan, hostHasRcon), (false, false, false));
    await end(t, m);
  });

  testWidgets('Settings lies over the page and moves by its title', (t) async {
    final m = await pumpApp(t);
    WindowViews.instance.openSettings!();
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    final panel = find.byType(ScrimPanel);
    expect(panel, findsOneWidget);
    final content = find.byWidget(t.widget<ScrimPanel>(panel).child);
    final at = t.getTopLeft(content);
    await t.dragFrom(at + const Offset(150, 12), const Offset(80, 50));
    await t.pump(const Duration(milliseconds: 300));
    final by = t.getTopLeft(content) - at;
    expect((by.dx > 40, by.dy > 20), (true, true), reason: 'moved by $by');
    await end(t, m);
  });

  testWidgets('a first visit starts with the choice of a game', (t) async {
    final m = await pumpApp(t);
    expect(key('game-picker-popup'), findsOneWidget);
    await t.tap(key('popup:Counter-Strike 1.6'));
    await settle(t);
    expect(m.game, 'Counter-Strike 1.6');
    expect(m.sidebarGames, <String>['Counter-Strike 1.6']);
    expect(key('game-picker-popup'), findsNothing);
    await end(t, m);
  });

  testWidgets('an address with a game opens it in the sidebar', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    expect(key('game-picker-popup'), findsNothing);
    expect(m.game, 'Counter-Strike 1.6');
    expect(m.sidebarGames, <String>['Counter-Strike 1.6']);
    expect(key('game:Counter-Strike 1.6'), findsOneWidget);
    await settle(t);
    await end(t, m);
  });

  testWidgets('WARDOGS out of the address is open for its tiers', (t) async {
    final m = await pumpApp(t, address: '?game=wardogs');
    expect(m.isWardogsGame, isTrue);
    expect(m.isOpen(m.game), isTrue);
    await settle(t);
    await end(t, m);
  });

  testWidgets('most players first, unless the user sorted', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    expect((m.sortColumn, m.sortAsc), ('players', false));
    expect([for (final r in m.view) r.rec.name], <String>['Dust 3', 'Dust 2', 'Dust 1']);
    await end(t, m);
    final n = await pumpApp(t, address: '?game=counterstrike16', saved: const <String, String>{'srv.sort': 'servers|1'});
    expect((n.sortColumn, n.sortAsc), ('servers', true));
    await settle(t);
    await end(t, n);
  });

  testWidgets('Preview waits for the first chosen server', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    expect(find.byType(DetailsBand), findsNothing);
    m.select(m.view.first);
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(DetailsBand), findsNothing, reason: 'the second click of a double click still finds its row');
    await settle(t);
    expect(find.byType(DetailsBand), findsOneWidget);
    await end(t, m);
  });

  testWidgets('a Preview the user closed stays closed', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16', saved: const <String, String>{'srv.info': '0'});
    await settle(t);
    m.select(m.view.first);
    await settle(t);
    expect(find.byType(DetailsBand), findsNothing);
    ui.setInfo(true);
    await settle(t);
    expect(find.byType(DetailsBand), findsOneWidget);
    await end(t, m);
  });

  testWidgets('Settings has the pages of a browser, takes the keys and closes with Escape', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    WindowViews.instance.openSettings!();
    await settle(t);
    expect((key('settings-tab:masters').evaluate().length, key('settings-tab:games').evaluate().length), (1, 1));
    await t.tap(key('settings-tab:masters'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect((key('settings:desktop-notice:masters').evaluate().length, key('settings:masters-feed-url').evaluate().length), (1, 0));
    await t.tap(key('settings-tab:games'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect((key('settings:desktop-notice:games').evaluate().length, key('settings:games-filter').evaluate().length), (1, 0));
    final asked = net.asked.length;
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    await settle(t);
    expect(net.asked.length, asked, reason: 'the list under the dialog is not refreshed');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(key('settings-window'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    await settle(t);
    expect(net.asked.length, asked + 1);
    await end(t, m);
  });

  testWidgets('Ctrl with plus, minus and 0 stays the zoom of the browser', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.equal);
    await t.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(ui.textStep, 0);
    await end(t, m);
  });

  testWidgets('a dialog over the page moves by its title', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    unawaited(showCredits(t.element(find.byType(ServersSidebar))));
    await settle(t);
    final box = key('dialog:credits');
    final at = t.getTopLeft(box);
    await t.dragFrom(at + const Offset(150, 12), const Offset(80, 50));
    await settle(t);
    final by = t.getTopLeft(box) - at;
    expect((by.dx > 40, by.dy > 20), (true, true), reason: 'moved by $by');
    expect(t.takeException(), isNull);
    await end(t, m);
  });

  testWidgets('Export offers what a page has: no folder, no passwords', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    showExportDialog(t.element(find.byType(ServersSidebar)), model: m, listName: 'Favorites', files: const ListFiles(''));
    await settle(t);
    for (final k in const <String>['export:browse', 'export:field:password', 'export:field:rconPassword', 'export:rcon-note']) {
      expect(key(k), findsNothing, reason: k);
    }
    expect(t.widget<SkinField>(key('export:path')).controller.text, 'Favorites.txt');
    await end(t, m);
  });

  testWidgets('Add a server offers the games of the feed and WARDOGS', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    showAddServer(t.element(find.byType(ServersSidebar)), m);
    await settle(t);
    expect(t.widget<ChoiceBox>(key('add:game')).choices, <String>['', 'Counter-Strike 1.6', 'Quake 3 Arena', 'WARDOGS']);
    await end(t, m);
  });

  testWidgets('a feed that fails leaves a favorite as it was', (t) async {
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    await m.addServers('Favorites', '8.8.4.1:27015', game: 'Counter-Strike 1.6');
    m.setTab(ServersTab.lists);
    await settle(t);
    final row = m.view.single;
    expect((row.online, row.pending), (true, false));
    net.webAll = null;
    m.net.clearMasters();
    await m.refreshEntries(all: true);
    await settle(t);
    expect((m.view.single.online, m.view.single.pending), (true, false));
    await end(t, m);
  });

  testWidgets('a wide tab shows the window floating, with its popups inside', (t) async {
    final m = await pumpApp(t, size: const Size(1920, 1080));
    const window = Rect.fromLTWH(240, 100, 1440, 880);
    expect(t.getRect(find.byType(ServersWindow)), window);
    final popup = t.getRect(key('game-picker-popup'));
    expect(window.expandToInclude(popup), window);
    expect(popup.top - t.getRect(key('game-picker')).bottom, inInclusiveRange(-1, 6));
    await t.tap(key('popup:Counter-Strike 1.6'));
    await settle(t);
    await t.tap(key('caption:stage'));
    await settle(t);
    expect(t.getRect(find.byType(ServersWindow)), const Rect.fromLTWH(0, 0, 1920, 1080));
    expect(t.takeException(), isNull);
    await end(t, m);
  });

  testWidgets('the floating window lies on a ground with the shortcut, and 2003 shows its grip and a lit title bar', (t) async {
    final opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() => openDesktopApp = before);
    final m = await pumpApp(t, size: const Size(1920, 1080), address: '?game=counterstrike16', saved: const <String, String>{'ui.skin': '2003', 'ui.theme': '2003 Original'});
    await settle(t);
    expect(t.takeException(), isNull);
    expect(AppActive.now.value, isTrue, reason: 'a page is in front when it loads');
    expect(key('stage-resize-grip'), findsOneWidget);
    expect(t.widget<ColoredBox>(key('stage-ground')).color, const Color(0xFF252A22));
    await t.tap(key('stage-desktop-shortcut'));
    await settle(t);
    expect(opened, <String>[desktopAppDownloadUrl]);
    await t.tap(key('caption:stage'));
    await settle(t);
    expect((key('stage-desktop-shortcut').evaluate().length, key('stage-resize-grip').evaluate().length), (0, 0));
    await end(t, m);
  });

  testWidgets('a dialog of a scrolled small tab stands in the part of the window in view', (t) async {
    final m = await pumpApp(t, size: const Size(700, 500), address: '?game=counterstrike16');
    await settle(t);
    WindowViews.instance.openSettings!();
    await settle(t);
    final dialog = t.getRect(find.byWidget(t.widget<ScrimPanel>(find.byType(ScrimPanel)).child));
    expect(const Rect.fromLTWH(0, 0, 700, 500).expandToInclude(dialog), const Rect.fromLTWH(0, 0, 700, 500), reason: '$dialog');
    // in the middle of the tab, though the window behind it is wider and scrolls
    expect(dialog.center.dx, closeTo(350, 1));
    expect(t.takeException(), isNull);
    await end(t, m);
  });

  testWidgets('a page has no Latency column, and its Preview no Ping line but the link to the desktop app', (t) async {
    final opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() => openDesktopApp = before);
    final m = await pumpApp(t, address: '?game=counterstrike16');
    await settle(t);
    expect(hostHasQueries, isFalse);
    expect(find.descendant(of: find.byType(ServerList), matching: find.text('Latency')), findsNothing);
    m.select(m.view.first);
    await settle(t);
    expect(find.byType(DetailsBand), findsOneWidget);
    expect((find.byType(BandGraph).evaluate().length, find.text('Ping:').evaluate().length, find.text('0 cvars').evaluate().length), (0, 0, 0));
    expect(find.byType(DesktopQueryHint), findsNWidgets(2));
    expect(find.textContaining('Live server queries require the desktop app.', findRichText: true), findsNWidgets(2));
    expect(t.takeException(), isNull);
    await end(t, m);
  });

  testWidgets('a game without a feed shows the way to the desktop app, and no traffic is measured', (t) async {
    final opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() => openDesktopApp = before);
    final m = await pumpApp(t, address: '?game=xonotic');
    await settle(t);
    expect(find.text('Xonotic requires the desktop app'), findsOneWidget);
    await t.tap(key('desktop-notice:download'));
    await settle(t);
    expect(opened, <String>[desktopAppUrl]);
    expect(key('traffic'), findsNothing);
    await end(t, m);
  });

  testWidgets('a small tab renders the responsive tablet shell instead of squeezing', (t) async {
    final m = await pumpApp(t, size: const Size(700, 500));
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(ServersWindow)), const Size(700, 500));
    expect(find.byType(TabletServersShell), findsOneWidget);
    await end(t, m);
  });
}
