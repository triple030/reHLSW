/// Adapter of area 13-settings.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';

import 'runner.dart';

/// The input of the old harness for client-json-load-bounds (tools/oracle/areas13-16/Settings.cs, Load).
Map<String, Object?> loadBoundsInput() => {
      'Font': 'No such font', 'Text': 99, 'Back': -4, 'Notice': 16, 'Action': 15, 'ZoomStep': 99, 'Language': '',
      'Blocked': [for (var i = 0; i < 600; i++) 'b$i'], 'FriendList': [for (var i = 0; i < 2100; i++) 'f$i'],
      'FriendNotes': {'dana': 'note\u202E ${'n' * 600}'}, 'Geometry': {'ServersWindow': '100,80,900,600'},
      'Ini': {'ui.theme': '2007', 'servers.refreshSeconds': '5'},
    };

Map<String, String> shippedLanguages() => {
      for (final f in Directory('${repoRoot().path}/data/lang').listSync().whereType<File>())
        if (f.path.endsWith('.txt')) f.uri.pathSegments.last.replaceAll('.txt', ''): f.readAsStringSync(),
    };

class SettingsAdapter extends AreaAdapter {
  @override
  String get area => '13-settings';

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    switch (c.id) {
      case 'client-json-defaults':
        (e! as Map<String, Object?>)['schemaVersion'] = Settings.schemaVersion;
      case 'client-json-load-bounds':
        // S16: an unknown font is the default font; S35: ZoomStep clamped to its font's range (Tahoma (small) -1..13)
        final m = e! as Map<String, Object?>;
        m['FontName'] = 'Tahoma (small)';
        m['Font (used)'] = 'Tahoma (small)';
        m['ZoomStep'] = 13;
        m['written fields'] = ['schemaVersion', ...(m['written fields']! as List)];
      case 'client-json-broken':
        // the same values as client-json-load-bounds (S35)
        (e! as Map<String, Object?>)['ZoomStep'] = 13;
      case 'start-window':
        // S45: Main and an unknown value open Servers (the main window of every new skin)
        for (final r in ((e! as Map<String, Object?>)['rows']! as List).cast<Map<String, Object?>>()) {
          if (r.remove('new') != null) {
            r['opens'] = ['Servers'];
            r['mainMenu'] = 'hidden';
          }
        }
      case 'language-copy':
        // the same rule: the old copy keeps its name plus .old
        for (final r in ((e! as Map<String, Object?>)['rows']! as List).cast<Map<String, Object?>>()) {
          if (r['result'] == 'replaced, old copy as .old') r['result'] = 'replaced, old copy as German.txt.old';
        }
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final exp = c.expected;
    switch (c.id) {
      case 'client-json-bad-copy':
        final fs = MemFs();
        final st = SettingsStore(fs: fs, dir: '/d', errorLine: (_) {});
        fs.write(st.path, utf8.encode(c.inputMap['clientJson']! as String));
        st.load();
        st.current.language = 'German';
        st.saveNow();
        final now = utf8.decode(fs.read(st.path)!);
        return {
          'afterNextSave': {
            'client.json': now == const JsonEncoder.withIndent('  ').convert(st.current.toJson()) ? 'the settings in memory' : now,
            'client.json.bad': fs.exists('${st.path}.bad') ? utf8.decode(fs.read('${st.path}.bad')!) : null,
          },
        };
      case 'client-json-broken':
        final fs = MemFs();
        final st = SettingsStore(fs: fs, dir: '/d', errorLine: (_) {});
        fs.write(st.path, utf8.encode(jsonEncode(loadBoundsInput())));
        st.load();
        fs.write(st.path, utf8.encode('{ not json'));
        var threw = false;
        try {
          st.load();
        } on Object {
          threw = true;
        }
        return {'loadThrows': threw, 'Language': st.current.language, 'ZoomStep': st.current.zoomStep};
      case 'client-json-defaults':
        return Settings().toJson();
      case 'client-json-load-bounds':
        final fs = MemFs();
        final st = SettingsStore(fs: fs, dir: '/d', errorLine: (_) {});
        fs.write(st.path, utf8.encode(jsonEncode(loadBoundsInput())));
        final s = st.load();
        return {
          'FontName': s.font, 'Font (used)': s.chatFont.name, 'ZoomStep': s.zoomStep, 'Language': s.language,
          'Ini.servers.refreshSeconds': s.get('servers.refreshSeconds'),
          // 13 S17a: the chat fields of the input are read past and not written
          'written fields': s.toJson().keys.toList(),
        };
      case 'data-folder-rules':
        final rows = <Object?>[];
        for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>()) {
          final fs = MemFs();
          final program = r['program']! as String;
          final dir = parentOf(program), data = '$dir/data';
          if (r['dataExists'] == true) fs.mkdirs(data);
          if (r['writable'] != true) fs.readOnlyDirs.addAll([dir, data]);
          final before = fs.dirExists(data);
          final profile = program.startsWith('/') ? '~/.config/rehlsw' : '%APPDATA%/reHLSW';
          final dataEnv = r['REHLSW_DATA']! as String;
          final got = DataFolders.resolve(dataOverride: dataEnv, program: program, profile: profile, fs: fs, pid: 4242);
          rows.add({
            'REHLSW_DATA': dataEnv, 'program': program, 'dataExists': r['dataExists'], 'writable': r['writable'], 'uses': got.data,
            if (!before && fs.dirExists(data) && got.data == data) 'creates': true,
            if (r.containsKey('why')) 'why': r['why'],
          });
        }
        return {'rows': rows};
      case 'font-fallback':
        final s = Settings.fromJson({'Font': c.inputMap['Font']});
        return {'FontName': s.font, 'Font (used)': s.chatFont.name};
      case 'geometry':
        final screens = [const Rect(0, 0, 1920, 1040)];
        return {
          'rows': [
            for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>())
              () {
                final g = Geometry.read(r['stored']! as String, screens, minW: 640, minH: 400);
                return {
                  'stored': r['stored'],
                  'position': g == null
                      ? 'none'
                      : g.positioned
                          ? '${g.x},${g.y}'
                          : g.legacy
                              ? 'none (legacy value)'
                              : 'none (placed as new)',
                  'size': g == null ? 'none' : '${g.w}x${g.h}',
                  if (r.containsKey('why')) 'why': r['why'],
                };
              }(),
          ],
        };
      case 'ini-values':
        final s = Settings()..ini.addAll((c.inputMap['Ini']! as Map).cast<String, String>());
        final res = <String, Object?>{};
        for (final k in ['b.one', 'b.zero', 'b.true', 'b.yes', 'b.empty', 'b.missing']) {
          res['GetBool($k, default false)'] = s.getBool(k, false);
          res['GetBool($k, default true)'] = s.getBool(k, true);
        }
        for (final k in ['i.ok', 'i.neg', 'i.bad', 'i.big', 'i.missing']) {
          res['GetInt($k, default 180)'] = s.getInt(k, 180);
        }
        final fs = MemFs();
        final st = SettingsStore(fs: fs, dir: '/d')..current = s;
        st.saveNow();
        res['unknown key after save'] = (SettingsStore(fs: fs, dir: '/d')..load()).current.ini['own.unknown.key'];
        return res;
      case 'language-copy':
        final rows = <Object?>[];
        for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>()) {
          final fs = MemFs();
          final shipped = '@name = Deutsch\n@version = ${r['shipped']}\nServers => Server\n';
          final user = r['userCopy'] as String?;
          final dest = '/d/lang/German.txt';
          if (user != null) {
            final v = RegExp(r'@version = (\d+)').firstMatch(user);
            fs.write(dest, utf8.encode('${v == null ? '' : '@version = ${v[1]}\n'}Servers => Mine\n'));
          }
          final res = Languages(fs: fs, userDir: '/d/lang', shipped: {'German': shipped}).ensureUserFiles()['German'];
          rows.add({
            'userCopy': user, 'shipped': r['shipped'],
            'result': res == 'replaced' && fs.exists('$dest.old') ? 'replaced, old copy as German.txt.old' : res,
          });
        }
        return {'rows': rows};
      case 'language-file':
        final m = Languages.parse(const LineSplitter().convert(c.inputMap['file']! as String));
        final keys = m.keys.toList()..sort();
        return {
          'entries': {
            for (final k in keys)
              (k.length > 40 ? '${k.substring(0, 20)}...(${k.length})' : k): m[k]!.length > 40 ? '(${m[k]!.length} characters)' : m[k],
          },
          'count': m.length,
        };
      case 'language-list':
        final fs = MemFs();
        for (final (n, body) in [
          ('Testish', '@name = Testish'), ('Test10', '@name = Test10'), ('Test2', '@name = Test2'), ('_draft', '@name = Draft'),
          ('Klingon', '@name = tlhIngan'), ('German', '@name = Deutsch (own)'),
        ]) {
          fs.write('/d/lang/$n.txt', utf8.encode('$body\n'));
        }
        final l = Languages(fs: fs, userDir: '/d/lang', shipped: const {}).available();
        return {'list': [for (final x in l) {'key': x.key, 'name': x.name}]};
      case 'languages-shipped':
        final sh = shippedLanguages();
        final l = Languages(fs: MemFs(), userDir: '/d/lang', shipped: sh);
        return {
          'languages': [
            {'key': 'English', 'name': 'English', 'version': null},
            for (final k in Languages.builtIn) {'key': k, 'name': l.displayName(k), 'version': Languages.versionOf(sh[k] ?? '')},
          ],
          'template': '_template.txt (@name = ${Languages.nameOf(const LineSplitter().convert(sh['_template']!))})',
        };
      case 'skins-themes':
        final u = Skins.resolve('Aero', 'x'), o = Skins.resolve('2003', 'reHLSW Dark');
        return {
          'skins': [for (final s in Skins.all) {'skin': s.name, 'themes': s.themes}],
          'default': {'ui.skin': Skins.defaultSkin, 'ui.theme': Skins.defaultTheme},
          'skinChosen': Skins.all.every((s) => Skins.themeOnSkinChange(s.name) == (s.name == Skins.retro ? 'Retro Dark' : s.themes.first))
              ? 'its first theme is selected (reHLSW Retro: Retro Dark)'
              : 'other',
          'unknown': {
            'ui.skin': 'Aero', 'ui.theme': 'x',
            'uses': u.skin == Skins.defaultSkin && u.theme == Skins.defaultTheme ? 'the default' : '${u.skin}/${u.theme}',
          },
          'themeOfOtherSkin': {'ui.skin': '2003', 'ui.theme': 'reHLSW Dark', 'uses': o.theme},
          // S24a: the removed skin Graphite reads as reHLSW
          'removedSkin': [
            for (final r in ((exp! as Map)['removedSkin'] as List).cast<Map<String, Object?>>())
              () {
                final base = r['ui.colour.base'] as String?;
                if (base != null) return {'ui.colour.base': base, 'uses': Skins.movedTheme(base)};
                final m = Skins.resolve(r['ui.skin'] as String?, r['ui.theme'] as String?);
                return {'ui.skin': r['ui.skin'], 'ui.theme': r['ui.theme'], 'uses': '${m.skin} / ${m.theme}'};
              }(),
          ],
          // S100v: the theme Modern reads as Retro Dark
          'modernTheme': [
            for (final r in ((exp as Map)['modernTheme'] as List).cast<Map<String, Object?>>())
              () {
                final base = r['ui.colour.base'] as String?;
                if (base != null) return {'ui.colour.base': base, 'uses': Skins.movedTheme(base)};
                final m = Skins.resolve(r['ui.skin'] as String?, r['ui.theme'] as String?);
                return {'ui.skin': r['ui.skin'], 'ui.theme': r['ui.theme'], 'uses': '${m.skin} / ${m.theme}'};
              }(),
          ],
          // S24c: the Windows skins read as themes of reHLSW Retro
          'movedSkin': [
            for (final r in (exp['movedSkin'] as List).cast<Map<String, Object?>>())
              () {
                final m = Skins.resolve(r['ui.skin'] as String?, r['ui.theme'] as String?);
                return {'ui.skin': r['ui.skin'], 'ui.theme': r['ui.theme'], 'uses': '${m.skin} / ${m.theme}'};
              }(),
          ],
        };
      case 'start-window':
        final rows = <Object?>[];
        for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>()) {
          final start = r['start'] as String?, last = r['last']! as String, tray = r['tray']! as bool;
          final on = StartPlan.of(start, last, tray: tray);
          rows.add({
            'start': start, 'last': last, 'tray': tray,
            'opens': on.opens,
            'mainMenu': on.mainMenu ? 'shown' : 'hidden',
            if (r.containsKey('why')) 'why': r['why'],
          });
        }
        final lw = LastWindows()
          ..opened('Servers')
          ..opened('Games');
        final a = lw.value;
        lw.closedByHand('Games');
        final b = lw.value;
        final kept = LastWindows('Servers,Games').value == 'Servers,Games' ? 'kept' : 'lost';
        return {
          'rows': rows,
          'lastWindow': {'opened Servers then Games': a, 'Games closed by hand': b, 'program ended': kept, 'closed for a game launch': kept},
        };
      case 'text-size-saved':
        return {
          'rows': [
            for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>())
              {'font': r['font'], 'saved': r['saved'], 'after restart': Settings.fromJson({'Font': r['font'], 'ZoomStep': r['saved']}).zoomStep},
          ],
        };
      case 'text-size-scope':
        return {
          'rows': [
            for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>())
              () {
                final step = r['step']! as int, theme = r['theme']! as String;
                if (Skins.isPixel(theme)) return {'step': step, 'theme': theme, 'font': 'pixel atlas Tahoma ${ChatFonts.tahomaPx(step)} px'};
                final d = ChatFonts.vectorDelta(step);
                return {
                  'step': step, 'theme': theme,
                  'base': d == 0 ? 'design size' : d > 0 ? 'design size + $d px (Tahoma 13 to ${13 + d})' : 'design size - ${-d} px',
                  if (r.containsKey('windows')) 'windows': ChatFonts.scope,
                };
              }(),
          ],
        };
      case 'text-size-steps':
        return {
          'fonts': [
            for (final f in ChatFonts.all)
              {
                'font': f.name, 'min': f.range.min, 'max': f.range.max,
                'steps': [
                  for (var s = f.range.min; s <= f.range.max; s++)
                    () {
                      final m = f.metrics(s);
                      return {'step': s, 'atlasKey': m.key, 'scale': m.scale, 'lineHeight': m.lineHeight, 'base': m.base};
                    }(),
                ],
              },
          ],
        };
      case 'theme-migration':
        return {
          'rows': [
            for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>())
              () {
                final m = Skins.migrate(r['old'] as String?);
                return {'old': r['old'], 'skin': m.skin, 'theme': m.theme};
              }(),
          ],
        };
      case 'window-places':
        return {
          'rememberPlaceAndSize': WindowPlaces.rememberPlaceAndSize,
          'keepsPlace': WindowPlaces.keepsPlace,
          'centredEveryTime': WindowPlaces.centredEveryTime,
          'besideRule': _besideChecked() ? WindowPlaces.besideRule : 'beside placement differs',
        };
    }
    throw StateError('no adapter for ${c.id}');
  }

  /// The beside rule against a small scene: right first, then left, never over a window, no room = centre (null).
  bool _besideChecked() {
    const screen = [Rect(0, 0, 1920, 1040)];
    final right = Geometry.beside(const Rect(100, 100, 600, 500), [], 500, 400, screen);
    final left = Geometry.beside(const Rect(1300, 100, 600, 500), [], 500, 400, screen);
    final none = Geometry.beside(const Rect(0, 0, 1920, 1040), [], 500, 400, screen);
    final other = Geometry.beside(const Rect(100, 100, 600, 500), [const Rect(700, 100, 600, 500)], 500, 400, screen);
    return right.toString() == '700,100,500,400' && left.toString() == '800,100,500,400' && none == null && other.toString() == '1300,100,500,400';
  }


}
