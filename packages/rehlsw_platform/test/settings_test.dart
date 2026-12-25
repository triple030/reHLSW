import 'dart:convert';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('size presets and zoom (S75, S76): list metrics of each preset, every one scaled by the text factor', () {
    expect(SizePreset.of(null), SizePreset.compact);
    expect(SizePreset.of('default'), SizePreset.normal);
    expect(SizePreset.of('design'), SizePreset.compact);
    expect(SizePreset.of('large').name, 'large');
    final c = SizePreset.compact, d = SizePreset.normal, l = SizePreset.large;
    expect([c.row, c.header, c.text, c.pad, c.infoRow, c.bandHeader], [17, 18, 11, 5, 20, 18]);
    expect([d.row, d.header, d.text, d.pad, d.infoRow, d.bandHeader], [20, 21, 11.5, 5, 20, 21]);
    expect([l.row, l.header, l.text, l.pad, l.infoRow, l.bandHeader], [23, 24, 12.5, 6, 22, 24]);
    // factor 1.0: nothing changes; text +2.75 (1.25) and +5.5 (1.5) scale the list metrics, whole pixels
    expect(c.zoom(0), 1.0);
    expect(c.scaled(17, 0), 17);
    expect(c.zoom(3), closeTo(14 / 11, 1e-9));
    expect(c.scaled(17, 3), 22);
    expect(c.scaled(5, 3), 6);
    expect(c.scaled(18, 6), 28);
  });

  test('typed keys with their ranges', () {
    final s = Settings()..ini.addAll({'servers.refreshSeconds': '5', 'srv.tab': '99999', 'update.auto': '0', 'ui.density': 'huge'});
    expect(s.intOf('servers.refreshSeconds'), 30);
    expect(s.intOf('srv.tab'), 1000);
    expect(s.boolOf('update.auto'), isFalse);
    expect(s.choiceOf('ui.density'), 'compact');
    expect(keyDef('lists.off.quake3')?.maxItems, 50);
    expect(isDroppedKey('classic.toolbar'), isTrue);
    expect(isDroppedKey('lists.service'), isTrue);
  });

  test('boolean keys have expected defaults (srv.hideDead/srv.hideFake off)', () {
    const expectedBools = <String, String>{
      'app.closeOnLaunch': '0',
      'ui.smooth': '0',
      'geo.enabled': '1',
      'srv.hideDead': '0',
      'srv.hideFake': '0',
      'srv.quickadd.fav': '1',
      'srv.ip': '1',
      'srv.f.noBots': '0',
      'gi.cvars': '1',
      'gi.window.cvars': '0',
      'gi.players': '1',
      'lan.installedOnly': '0',
      'games.availableClosed': '0',
      'games.picker.installedOnly': '0',
      'hint.steamKey': '0',
    };
    final wrong = <String>[];
    for (final e in expectedBools.entries) {
      final d = keyDef(e.key);
      if (d == null || d.kind != KeyKind.boolean || d.def != e.value) {
        wrong.add('${e.key}: got ${d?.def}, want ${e.value}');
      }
    }
    expect(wrong, isEmpty);
    expect(Settings().boolOf('srv.hideDead'), isFalse);
    expect(Settings().boolOf('srv.hideFake'), isFalse);
  });

  test('toolbar icon mode and the band panels (05 L0, 06 S0)', () {
    final s = Settings();
    expect(s.choiceOf('ui.toolbar.icons'), 'text');
    s.set('ui.toolbar.icons', 'icons');
    expect(s.choiceOf('ui.toolbar.icons'), 'icons');
    s.set('ui.toolbar.icons', 'big');
    expect(s.choiceOf('ui.toolbar.icons'), 'text');
    expect(s.boolOf('gi.cvars'), isTrue);
    expect(s.boolOf('gi.players'), isTrue);
    expect(s.boolOf('srv.ip'), isTrue);
    expect(keyDef('srv.hide')?.maxItems, 20);
  });

  test('13 S17a the chat fields of an older settings file are read past and not written', () {
    const old = <String, Object?>{
      'Font': 'Tahoma', 'Text': 4, 'Back': 2, 'Notice': 5, 'Action': 6, 'BackHex': '#102030', 'Timestamps': false, 'TimestampSeconds': false,
      'ShowJoinPart': false, 'RoomsAtStartup': false, 'SlimFriends': false, 'TreeW': 120, 'NickW': 90, 'MdiMaximized': false,
      'Geometry': {'ServersWindow': '100,80,900,600'}, 'AutoJoin': ['#lobby', '#quake'], 'Favorites': ['a'], 'Blocked': ['x'], 'Removed': ['y'],
      'FriendList': ['lee'], 'OwnFriendList': true, 'FriendsOff': true, 'FriendNames': {'lee': 'Lee'}, 'FriendNotes': {'lee': 'note'},
      'Status': 'Away', 'CustomText': 'afk', 'Accounts': {'irc.example.org:6697|dana': {'FriendList': ['kim'], 'Status': 'Away'}},
      'HideTrayNotice': true, 'ZoomStep': 2, 'InstallRoot': 'D:/Games', 'Language': 'German', 'Ini': {'ui.skin': '2003'},
    };
    final fs = MemFs()..write('/d/settings.json', utf8.encode(jsonEncode(old)));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    final s = store.load();
    expect([s.font, s.hideTrayNotice, s.zoomStep, s.installRoot, s.language, s.get('ui.skin')], ['Tahoma', true, 2, 'D:/Games', 'German', '2003']);
    store.saveNow();
    final written = jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map;
    expect(written, {'schemaVersion': 1, 'Font': 'Tahoma', 'HideTrayNotice': true, 'ZoomStep': 2, 'InstallRoot': 'D:/Games', 'Language': 'German', 'Ini': {'ui.skin': '2003'}});
  });

  test('13 S19h the Friends, chat and IRC keys are dropped: read without an error, never written (S10a)', () {
    const old = <String, String>{
      'chat.on': '1', 'chat.startup': '0', 'chat.mode': 'irc', 'chat.nick': 'dana', 'chat.custom': 'afk', 'chat.status': 'Away',
      'chat.shareStatus': '0', 'chat.shareGame': '0', 'chat.shareServer': '0', 'chat.avatar': '0123456789abcdef', 'chat.readUpTo': 'a|1',
      'chat.fwnote': '1', 'chat.nowPlaying': '1', 'friends.in': 'lee', 'friends.out': 'kim', 'friends.declined': 'x', 'friends.done': 'y',
      'friends.slim2007': '1', 'irc.custom': '1', 'irc.host': 'chat.example.org', 'irc.port': '6697', 'irc.fp': 'aa', 'irc.host.custom': 'irc.example.org',
      'irc.port.custom': '6667', 'irc.fp.custom': 'bb', 'irc.notls.custom': '1', 'irc.account': 'dana', 'irc.autojoin.custom.irc.example.org': '#a,#b',
      'irc.popup.query': '0', 'irc.recent': 'irc.example.org/6697/1', 'irc.log': 'daily', 'irc.log.daily': '1', 'irc.log.stamps': '0', 'irc.skin': 'xp-blue',
      'irc.login': 'bridge', 'irc.bridgeurl': 'https://bridge.example.org:8443', 'irc.bridgefp': 'cc', 'irc.bridgeport': '8443',
      'irc.pinned.irc.quakenet.org': '#quake.de,#linuxhelp', 'notify.popup': '0', 'notify.toast': '0', 'notify.blink': '0', 'toast.sec': '9',
      'toast.sec.message': '9', 'theme': 'mIRC', 'c.text': '#ffffff', 'c.notice': '#ff0000', 'c.select': '#000000',
    };
    for (final k in old.keys) {
      expect(keyDef(k), isNull, reason: k);
      expect(isDroppedKey(k), isTrue, reason: k);
    }
    expect(keyTable.where((k) => RegExp(r'^(chat|friends|irc|notify|toast|c)\.|^theme$').hasMatch(k.key)), isEmpty);
    // keys that look alike stay
    for (final k in const <String>['ui.theme', 'crash.seen', 'own.unknown.key']) {
      expect(isDroppedKey(k), isFalse, reason: k);
    }
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({
        'Ini': {...old, 'ui.theme': 'reHLSW Dark', 'own.unknown.key': 'kept'}
      })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    final s = store.load();
    expect(s.ini, {'ui.theme': 'reHLSW Dark', 'own.unknown.key': 'kept'});
    s.set('irc.host', 'again.example.org');
    store.saveNow();
    final ini = (jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'] as Map;
    expect(ini, {'ui.theme': 'reHLSW Dark', 'own.unknown.key': 'kept'});
  });

  test('13 S40b a saved start window Friends or Rooms is Servers; neither is kept in the last windows', () {
    for (final w in const <String>['Friends', 'Rooms']) {
      final s = Settings()..set('app.startWindow', w);
      expect(s.choiceOf('app.startWindow'), 'Servers', reason: w);
      expect(StartPlan.of(w, '', tray: true).opens, ['Servers'], reason: w);
    }
    expect(StartPlan.of('Last', 'Friends,Games,Rooms,Servers', tray: true).opens, ['Games', 'Servers']);
    expect((LastWindows('Games')..opened('Friends')..opened('Rooms')).value, 'Games');
    for (final n in const <String>['friends', 'rooms', 'irc', 'Friends', 'IRC']) {
      expect(IpcCommand.parse('open $n').kind, IpcKind.front, reason: n);
    }
  });

  test('the welcome tour keys are dropped (13 S71, S10a)', () {
    expect(keyTable.where((k) => k.key.startsWith('tour') || k.key.startsWith('welcome')), isEmpty);
    for (final k in const <String>['tour.done', 'welcome.done']) {
      expect(keyDef(k), isNull, reason: k);
      expect(isDroppedKey(k), isTrue, reason: k);
    }
    final fs = MemFs();
    fs.write('/d/settings.json', utf8.encode(jsonEncode({
      'Ini': {'tour.done': '1', 'welcome.done': '1', 'update.url': 'https://lists.example.org'}
    })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    final loaded = store.load();
    expect(loaded.get('tour.done'), '');
    expect(loaded.get('welcome.done'), '');
    store.saveNow();
    final ini = (jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'] as Map;
    expect(ini, {'update.url': 'https://lists.example.org'});
  });

  test('15 B70 the usage statistics keys are dropped: read without an error, never written (13 S10a)', () {
    for (final k in const <String>['telemetry.on', 'telemetry.asked', 'telemetry.id', 'telemetry.day', 'telemetry.first']) {
      expect(keyDef(k), isNull, reason: k);
      expect(isDroppedKey(k), isTrue, reason: k);
    }
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({
        'Ini': {'telemetry.on': '1', 'telemetry.asked': '1', 'telemetry.id': '0f0e0d0c-0b0a-4908-8706-050403020100', 'tour.done': '1', 'update.url': 'https://lists.example.org'}
      })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    expect(store.load().ini, {'update.url': 'https://lists.example.org'});
    store.saveNow();
    final ini = (jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'] as Map;
    expect(ini, {'update.url': 'https://lists.example.org'});
  });

  test('13 S19j the keys of the Games pane are dropped: read without an error, never written; other srv keys stay', () {
    expect(isDroppedKey('srv.games'), isTrue);
    expect(isDroppedKey('srv.gamesW'), isTrue);
    expect(isDroppedKey('srv.info'), isFalse);
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({
        'Ini': {'srv.games': '0', 'srv.gamesW': '320', 'srv.info': '1'}
      })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    expect(store.load().ini, {'srv.info': '1'});
    store.saveNow();
    final ini = (jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'] as Map;
    expect(ini, {'srv.info': '1'});
  });

  test('15 B93 the LAN beacon key is dropped: read without an error, never written (13 S10a)', () {
    expect(keyDef('lan.beacon'), isNull);
    expect(isDroppedKey('lan.beacon'), isTrue);
    // the keys of the LAN search stay
    for (final k in const <String>['lan.installedOnly', 'lan.knownHosts', 'lan.knownServers']) {
      expect(keyDef(k), isNotNull, reason: k);
      expect(isDroppedKey(k), isFalse, reason: k);
    }
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({
        'Ini': {'lan.beacon': '1', 'lan.knownHosts': '192.168.1.5'}
      })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    expect(store.load().ini, {'lan.knownHosts': '192.168.1.5'});
    store.saveNow();
    expect((jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'], {'lan.knownHosts': '192.168.1.5'});
  });

  test('15 B42 the content pack keys are dropped: read without an error, never written (13 S10a)', () {
    for (final k in const <String>['content.off', 'content.version']) {
      expect(keyDef(k), isNull, reason: k);
      expect(isDroppedKey(k), isTrue, reason: k);
    }
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({
        'Ini': {'content.off': 'alpha,zeta', 'content.version': '7', 'update.url': 'https://lists.example.org'}
      })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    expect(store.load().ini, {'update.url': 'https://lists.example.org'});
    store.saveNow();
    final ini = (jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'] as Map;
    expect(ini, {'update.url': 'https://lists.example.org'});
  });

  test('the removed backend and news keys are dropped: read without an error, never written (13 S10a)', () {
    for (final k in const <String>['backend.url', 'backend.fp', 'news.url', 'news.lastCheck', 'news.cache', 'news.seen', 'news.version']) {
      expect(keyDef(k), isNull, reason: k);
      expect(isDroppedKey(k), isTrue, reason: k);
    }
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({
        'Ini': {'backend.url': 'https://lists.example.org', 'news.url': 'https://news.example.org', 'news.version': '3', 'update.url': 'https://updates.example.org'}
      })));
    final store = SettingsStore(fs: fs, dir: '/d', errorLine: (l) => fail(l));
    expect(store.load().ini, {'update.url': 'https://updates.example.org'});
    store.saveNow();
    final ini = (jsonDecode(utf8.decode(fs.read('/d/settings.json')!)) as Map)['Ini'] as Map;
    expect(ini, {'update.url': 'https://updates.example.org'});
  });

  test('all 20 curated themes are available across all 3 active skins and preserved on skin switch', () {
    expect(Skins.curatedThemes.length, 20);
    expect(Skins.byName('reHLSW')!.themes.length, 22);
    expect(Skins.byName('reHLSW Retro')!.themes.length, 22);
    expect(Skins.byName('2003')!.themes.length, 21);
    for (final s in Skins.all) {
      for (final theme in Skins.curatedThemes) {
        expect(Skins.resolve(s.name, theme), (skin: s.name, theme: theme));
        expect(Skins.themeOnSkinChange(s.name, theme), theme);
      }
    }
    expect(Skins.themeOnSkinChange('2003', 'reHLSW Dark'), '2003 Original');
    expect(Skins.themeOnSkinChange('reHLSW Retro', '2003 Original'), 'Retro Dark');
    // Renamed theme names map cleanly to their new canonical names.
    expect(Skins.movedTheme('Carbon'), 'Dark Grey');
    expect(Skins.movedTheme('Smoked Glass'), 'Dark Glass');
    expect(Skins.movedTheme('Monochrome'), 'Black & White');
    expect(Skins.movedTheme('Void'), 'Black');
    expect(Skins.movedTheme('Source'), 'Grey & Orange');
    expect(Skins.movedTheme('Gunmetal'), 'Classic Dark');
    expect(Skins.movedTheme('Phantom'), 'Night');
    expect(Skins.movedTheme('Amber'), 'Black & Gold');
    expect(Skins.movedTheme('Crimson'), 'Black & Red');
    expect(Skins.movedTheme('Sage'), 'Moss');
    expect(Skins.movedTheme('Cobalt'), 'Deep Blue');
    expect(Skins.movedTheme('Deep Marine'), 'Navy');
    expect(Skins.movedTheme('Ice Steel'), 'Black & Blue');
    expect(Skins.movedTheme('Obsidian'), 'Noir Glass');
    expect(Skins.movedTheme('Steel Blue'), 'Steel');
    // Older legacy aliases map directly to the new canonical names.
    expect(Skins.movedTheme('Noir'), 'Noir Glass');
    expect(Skins.movedTheme('Obsidian Glass'), 'Noir Glass');
    expect(Skins.movedTheme('Midnight'), 'Noir Glass');
    expect(Skins.movedTheme('Smoke'), 'Dark Glass');
    expect(Skins.movedTheme('Espresso'), 'Dark Glass');
    expect(Skins.movedTheme('Slate'), 'Slate Glass');
    expect(Skins.movedTheme('Sven Slate'), 'Slate Glass');
    expect(Skins.movedTheme('Marine'), 'Steel');
    expect(Skins.movedTheme('Steel Tactical'), 'Steel');
    expect(Skins.movedTheme('Ink'), 'Navy');
    expect(Skins.movedTheme('Cyber Indigo'), 'Navy');
    expect(Skins.movedTheme('Amethyst'), 'Navy');
    expect(Skins.movedTheme('Kanagawa'), 'Navy');
    expect(Skins.movedTheme('Clear Dark'), 'Black');
    expect(Skins.movedTheme('Khaki Glass'), 'Khaki');
    expect(Skins.movedTheme('Sage Glass'), 'Moss');
    expect(Skins.movedTheme('Pine'), 'Moss');
    expect(Skins.movedTheme('Phosphor CRT'), 'Moss');
    expect(Skins.movedTheme('Everforest'), 'Moss');
    expect(Skins.movedTheme('Mist'), 'Paper');
    expect(Skins.movedTheme('Swiss Blueprint'), 'Paper');
    expect(Skins.movedTheme('Frost'), 'Paper');
    expect(Skins.movedTheme('Parchment'), 'Paper');
    expect(Skins.movedTheme('Gruvbox Light'), 'Paper');
    expect(Skins.movedTheme('Alabaster'), 'Paper');
    expect(Skins.movedTheme('Linen'), 'Paper');
    expect(Skins.movedTheme('Stone'), 'Paper');
    expect(Skins.movedTheme('Solar'), 'Paper');
    expect(Skins.movedTheme('Graphite'), 'Dark Grey');
    expect(Skins.movedTheme('Mocha'), 'Dark Grey');
    expect(Skins.movedTheme('Rose Pine'), 'Black & Red');
    expect(Skins.movedTheme('Quake Crimson'), 'Black & Red');
    expect(Skins.movedTheme('Nord'), 'Black & Blue');
    expect(Skins.movedTheme('Cobalt Glass'), 'Deep Blue');
    expect(Skins.movedTheme('Tokyo'), 'Deep Blue');
    expect(Skins.movedTheme('Olive'), 'Classic Dark');
    expect(Skins.movedTheme('Steam Olive'), 'Classic Dark');
    expect(Skins.movedTheme('Tactical Olive'), 'Classic Dark');
    expect(Skins.movedTheme('Amber Glass'), 'Black & Gold');
    expect(Skins.movedTheme('Hazard Amber'), 'Black & Gold');
    expect(Skins.movedTheme('Gruvbox Dark'), 'Gruvbox');
    expect(Skins.resolve('reHLSW', 'Carbon'), (skin: 'reHLSW', theme: 'Dark Grey'));
    expect(Skins.resolve('2003', 'Obsidian'), (skin: '2003', theme: 'Noir Glass'));
    expect(Skins.resolve('reHLSW Retro', 'Smoked Glass'), (skin: 'reHLSW Retro', theme: 'Dark Glass'));
    // Current first-class curated themes stay unchanged.
    for (final name in Skins.curatedThemes) {
      expect(Skins.movedTheme(name), name);
    }
  });

  test('SettingsStore.reset cancels pending saves and restores defaults without writing', () async {
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({'Font': 'Tahoma', 'ZoomStep': 2, 'Language': 'German', 'Ini': {'ui.skin': '2003'}})));
    final timers = FakeTimers(FakeClock());
    final store = SettingsStore(fs: fs, dir: '/d', timers: timers, errorLine: (_) {});
    final ref = store.load();
    ref
      ..hideTrayNotice = true
      ..installRoot = 'D:/Games'
      ..set('srv.tab', '2');
    store.saveSoon();
    expect(store.pending, isTrue);

    fs.delete('/d/settings.json');
    store.reset();

    expect(identical(store.current, ref), isTrue);
    expect(store.pending, isFalse);
    expect(store.lastWriteOk, isTrue);
    expect(store.held, isFalse);
    expect([ref.font, ref.hideTrayNotice, ref.zoomStep, ref.language, ref.installRoot, ref.ini], [ChatFonts.defaultName, false, 0, 'English', '', isEmpty]);
    await timers.advance(const Duration(seconds: 2));
    expect(fs.exists('/d/settings.json'), isFalse);
  });

  test('SettingsStore.takeOver handles deleted settings file and resetIfMissing clears dirty values', () async {
    final fs = MemFs()
      ..write('/d/settings.json', utf8.encode(jsonEncode({'Font': 'Tahoma', 'Language': 'German', 'Ini': {'ui.skin': '2003'}})));
    final timers = FakeTimers(FakeClock());
    var notified = 0;
    final store = SettingsStore(fs: fs, dir: '/d', timers: timers, errorLine: (_) {})
      ..onTakenOver = () => notified++;
    store.load();

    // Default takeOver resets unchanged keys when the file was removed while preserving local edits.
    store.current.set('srv.tab', '1');
    fs.delete('/d/settings.json');
    expect(store.takeOver(), isTrue);
    expect(notified, 1);
    expect(store.current.font, ChatFonts.defaultName);
    expect(store.current.language, 'English');
    expect(store.current.get('ui.skin'), '');
    expect(store.current.get('srv.tab'), '1');

    // Another tab deleting settings with resetIfMissing clears dirty values and pending saves too.
    store.current
      ..font = 'Tahoma'
      ..set('ui.skin', '2003');
    store.saveSoon();
    expect(store.pending, isTrue);
    expect(store.takeOver(resetIfMissing: true), isTrue);
    expect(notified, 2);
    expect(store.pending, isFalse);
    expect(store.current.font, ChatFonts.defaultName);
    expect(store.current.ini, isEmpty);
    await timers.advance(const Duration(seconds: 2));
    expect(fs.exists('/d/settings.json'), isFalse);
  });

  test('DataFolders.resolve never enters portable mode for protected or .packaged directories even with writable data/', () {
    for (final prog in const [
      '/opt/rehlsw/rehlsw',
      '/usr/lib/rehlsw/rehlsw',
      'C:/Program Files/reHLSW/reHLSW.exe',
    ]) {
      final fs = MemFs();
      final dir = parentOf(prog);
      fs.mkdirs(joinPath(dir, 'data'));
      final profile = prog.startsWith('/') ? '/root/.config/rehlsw' : 'C:/Users/admin/AppData/Roaming/reHLSW';
      final res = DataFolders.resolve(dataOverride: '', program: prog, profile: profile, fs: fs, pid: 100);
      expect(res.portable, isFalse, reason: prog);
      expect(res.data, profile, reason: prog);
    }

    // Non-protected writable folder with .packaged marker and writable data/ stays in profile mode.
    final fs = MemFs()
      ..mkdirs('/srv/custom/rehlsw/data')
      ..write('/srv/custom/rehlsw/.packaged', utf8.encode('package=deb\n'));
    final packagedRes = DataFolders.resolve(
      dataOverride: '',
      program: '/srv/custom/rehlsw/rehlsw',
      profile: '/home/user/.config/rehlsw',
      fs: fs,
      pid: 101,
    );
    expect(packagedRes.portable, isFalse);
    expect(packagedRes.data, '/home/user/.config/rehlsw');
  });
}
