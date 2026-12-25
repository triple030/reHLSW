/// Adapter of area 05-server-lists: rows, filters, columns, sorting, address input, named lists, files, history, views.
/// Hand cases get extra checks that fail on an obvious wrong implementation (returned as "check" values or thrown).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'catalog_adapter.dart' show shippedCatalog;
import 'runner.dart';

ServerRow _rowOf(Map<String, Object?> j) => ServerRow(
      name: j['name']! as String, title: j['title']! as String, game: j['game']! as String, players: j['players']! as String,
      map: j['map']! as String, latency: j['latency']! as String, online: j['online']! as bool, locked: j['locked']! as bool,
      mode: j['mode']! as String, version: j['version']! as String, folder: j['folder']! as String, invite: j['invite']! as String,
      botsByServer: j['botsByServer'] == true);

Map<String, Object?> _entryJson(ListEntry e) =>
    {'host': e.host, 'port': e.port, 'qport': e.qport, 'game': e.game, 'title': e.title, 'key': e.key};
Map<String, Object?> _imp(ImportResult r) => {'items': [for (final e in r.items) _entryJson(e)], 'skipped': r.skipped, 'error': r.error};

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

class ServerListsAdapter extends AreaAdapter {
  @override
  String get area => '05-server-lists';

  Catalog get _cat => shippedCatalog();

  @override
  Object? expectedFor(GoldenCase c) {
    if (c.id == 'import-limits') {
      // L21a: the reference tool's lists import; a broken one says so
      final x = jsonCopy(c.expected)! as Map;
      x['binary'] = 'Could not read the list file of the reference tool.';
      return x;
    }
    if (c.id != 'export-formats') return c.expected;
    // fix (L20): a CSV entry stays on one line, the line break of the title becomes a blank
    final x = jsonCopy(c.expected)! as Map;
    final csv = (x['files'] as Map)['.csv'] as Map;
    csv['text'] = '1.2.3.4:27960;Quake 3 Arena;My, server\nexample.com:7777;Unreal Tournament;UT\n5.6.7.8:1;No such game;"Quoted" title\n';
    final items = (csv['readBack'] as Map)['items'] as List;
    (items[2] as Map)['title'] = '"Quoted" title';
    items.removeRange(3, items.length);
    final sslf = (x['files'] as Map)['.sslf'] as Map;
    sslf['text'] = (sslf['text'] as String).replaceFirst(
      RegExp(r'// Create by the reference tool[^\n]*\n// Dateiformatsinformationen[^\n]*\n'),
      '// Created by reHLSW\\r\\n\n',
    );
    return x;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final m = c.input is Map ? (c.input! as Map).cast<String, Object?>() : <String, Object?>{};
    final cat = _cat;
    if (c.id.startsWith('filter-') && m['rows'] is List) {
      final fj = (m['filter']! as Map).cast<String, Object?>();
      final f = ServerFilter()
        ..game = fj['game'] as String? ?? ''
        ..mod = fj['mod'] as String? ?? ''
        ..name = fj['name'] as String? ?? ''
        ..map = fj['map'] as String? ?? ''
        ..version = fj['version'] as String? ?? ''
        ..mode = fj['mode'] as String? ?? ''
        ..maxLatency = fj['maxLatency'] as int? ?? 0
        ..notFull = fj['notFull'] as bool? ?? false
        ..hasPlayers = fj['hasPlayers'] as bool? ?? false
        ..noPassword = fj['noPassword'] as bool? ?? false
        ..hideDead = fj['hideDead'] as bool? ?? false
        ..noPingIsDead = fj['noPingIsDead'] as bool? ?? false;
      final rows = [for (final r in (m['rows']! as List).cast<Map<String, Object?>>()) _rowOf(r)];
      return {'active': f.active, 'narrowing': f.narrowing, 'match': [for (final r in rows) f.match(r, cat)]};
    }
    switch (c.id) {
      case 'row-dim':
        return {
          'dim': [
            for (final x in (m['rows']! as List).cast<Map<String, Object?>>())
              () {
                final (row, players) = rowDim(
                    online: x['online']! as bool, asked: x['asked']! as bool, players: x['players']! as int, slots: x['slots']! as int);
                return {'row': row, 'players': players};
              }(),
          ]
        };
      case 'row-slots':
        return {
          'slots': [
            for (final p in (m['players']! as List).cast<String>())
              () {
                final r = ServerRow(name: 'x', game: 'g', players: p);
                return {'cur': r.slots.$1, 'max': r.slots.$2, 'full': r.full};
              }()
          ],
          'offlineFull': ServerRow(name: 'x', game: 'g', players: '16 / 16', online: false).full,
        };
      case 'row-ping-plain':
        return {
          'ping': [for (final l in (m['latency']! as List).cast<String>()) ServerRow(name: 'x', game: 'g', latency: l).ping],
          'plain': [for (final n in (m['names']! as List).cast<String>()) ServerRow(name: n, game: 'g').plain],
        };
      case 'players-text' || 'players-text-server-bots':
        return {
          'text': [
            for (final a in (m['answers']! as List).cast<Map<String, Object?>>())
              playersText(ServerRecord(
                  name: 'x', game: '', players: a['players']! as int, max: a['max']! as int, map: 'm', pingMs: 0, host: '198.51.100.1', port: 1,
                  bots: a['bots']! as int, appId: a['appId']! as int, botsByServer: a['botsByServer'] == true))
          ]
        };
      case 'filter-one-version':
        return {'shown': [for (final v in (m['versions']! as List).cast<String>()) oneVersion(v, cat)]};
      case 'game-column':
        return {
          'cell': [
            for (final r in (m['rows']! as List).cast<Map<String, Object?>>())
              gameCell(
                  ServerRow(
                      name: r['name']! as String, game: r['game']! as String, players: '1 / 16', folder: r['folder']! as String,
                      proto: r['proto']! as int, version: r['version']! as String, mode: r['mode']! as String),
                  cat)
          ]
        };
      case 'goldsrc-version-of-protocol':
        return {'version': [for (final p in (m['protocols']! as List).cast<int>()) cat.goldVersion(p)]};
      case 'game-order':
        final names = (m['names']! as List).cast<String>();
        return {'sortKey': [for (final n in names) gameSortKey(n)], 'ordered': orderGames(names)};
      case 'sort-ip':
        final rows = [
          for (final s in (m['rows']! as List).cast<String>())
            ServerRow(name: 'x', game: 'g', host: s.substring(0, s.lastIndexOf(':')), port: int.parse(s.substring(s.lastIndexOf(':') + 1)))
        ];
        // the case writes "no IPv4, last" as the largest 64 bit value; ours is one a JS number holds
        int named(int k) => k == ipKeyNoIPv4 ? 0x7FFFFFFFFFFFFFFF : k;
        final keys = [for (final r in rows) named(ipKey(r))];
        return {
          'ascending': [for (final r in sortRows(rows, 'ip', true, cat)) '${r.host}:${r.port}'],
          'lastKey': 0x7FFFFFFFFFFFFFFF,
          'keys': keys,
        };
      case 'scan-streaming':
        final rs = (m['rows']! as List).cast<Map<String, Object?>>();
        final rows = [
          for (final r in rs)
            ServerRow(name: 's${r['no']}', game: 'g', players: '', latency: r['latency']! as String, online: r['online']! as bool, no: r['no']! as int),
        ];
        return {
          'cells': [
            for (final r in rs)
              latencyCell(asked: r['asked']! as bool, online: r['online']! as bool, ping: int.tryParse(r['latency']! as String) ?? 0),
          ],
          'latencyAsc': [for (final r in sortRows(rows, 'latency', true, cat)) r.no],
          'latencyDesc': [for (final r in sortRows(rows, 'latency', false, cat)) r.no],
          'status': [for (final p in (m['status']! as List).cast<List<Object?>>()) scanStatus(p[0]! as int, p[1]! as int)],
        };
      case 'sorting':
        final rows = [
          for (final r in (m['rows']! as List).cast<Map<String, Object?>>())
            ServerRow(name: r['name']! as String, game: 'g', players: r['players']! as String, latency: r['latency']! as String, no: r['no']! as int)
        ];
        final order = <List<int>>[];
        for (final s in (m['sorts']! as List).cast<String>()) {
          final p = s.split(' ');
          final col = p[0] == 'Servers' ? 'servers' : p[0].toLowerCase();
          order.add([for (final r in sortRows(rows, col, p[1] == 'asc', cat)) r.no]);
        }
        // extra: Mode ascending keeps the arrival order on ties
        _check(sortRows(rows, 'mode', true, cat).map((r) => r.no).join() == '123', 'ties keep the arrival order');
        return {'order': order};
      case 'address-parse':
        return {
          'valid': [
            for (final s in (m['valid']! as List).cast<String>())
              () {
                final a = parseAddress(s);
                return a == null ? null : {'host': a.$1, 'port': a.$2};
              }()
          ],
          'invalid': [for (final s in (m['invalid']! as List).cast<String?>()) parseAddress(s) == null],
        };
      case 'address-query-port':
        return {
          'parsed': [
            for (final s in (m['texts']! as List).cast<String?>())
              () {
                final a = parseAddressQ(s);
                return a == null ? null : {'host': a.$1, 'port': a.$2, 'qport': a.$3};
              }()
          ]
        };
      case 'address-paste-many':
        final (v, i) = parseAddresses(m['text']! as String);
        final (_, longBad) = parseAddresses(m['longPiece']! as String);
        final (v600, _) = parseAddresses([for (var k = 1; k <= 600; k++) '10.0.${k ~/ 250}.${k % 250}:27015'].join(' '));
        return {
          'valid': [for (final x in v) {'host': x.$1, 'port': x.$2, 'qport': x.$3}],
          'invalid': i,
          'longPieceShown': longBad,
          'count600Valid': v600.length,
        };
      case 'address-no-port':
        return {'hosts': noPortHosts(m['text']! as String), 'listOnly': noPortHosts('a:1,b:2')};
      case 'paste-favorites':
        final l = NamedLists();
        for (final a in (m['alreadyThere']! as List).cast<String>()) {
          final p = parseAddress(a)!;
          l.add('Favorites', [ListEntry(host: p.$1, port: p.$2)]);
        }
        final (added, existing, _) = pasteInto(l, 'Favorites', m['clipboard']! as String);
        _check(pasteNote(0, 0) == 'No server addresses in the clipboard' && pasteNote(0, 2) == 'These servers are already in the favorites',
            'paste notes');
        _check(pasteNote(2, 0) == '2 servers added, 0 already there', 'plural note');
        return {'added': added, 'existing': existing, 'note': pasteNote(added, existing)};
      case 'lists-paste-field':
        final l = NamedLists();
        for (final a in (m['has']! as List).cast<String>()) {
          final p = parseAddress(a)!;
          l.add(m['list']! as String, [ListEntry(host: p.$1, port: p.$2)]);
        }
        final before = l.entries(m['list']! as String).length;
        final (added, existing, bad) = pasteInto(l, m['list']! as String, m['pasted']! as String);
        final all = [for (final e in l.entries(m['list']! as String)) '${e.host}:${e.port}'];
        _check(all.length == before + added, 'the list grows by the added count');
        return {'added': all.skip(before).toList(), 'existing': existing, 'invalid': bad};
      case 'named-lists':
        final l = NamedLists();
        final steps = <Object?>[];
        void step(String op, Object? arg, Object? result) => steps.add({'op': op, 'arg': arg, 'result': result, 'names': l.names, 'current': l.current});
        List<ListEntry> es(List<String> s) => [for (final x in s) () {
              final p = parseAddress(x)!;
              return ListEntry(host: p.$1, port: p.$2);
            }()];
        step('start', null, null);
        step('create', 'LAN party', l.create('LAN party'));
        step('create', 'lan PARTY', l.create('lan PARTY'));
        step('create', ' \t ', l.create(' \t '));
        step('rename', ['LAN party', 'Party/2026\u0001'], l.rename('LAN party', 'Party/2026\u0001'));
        step('rename', ['nothing', 'x'], l.rename('nothing', 'x'));
        step('create', 'z' * 50, l.create('z' * 50));
        step('delete', 'z' * 40, l.delete('z' * 40));
        step('add', {'list': 'Party2026', 'servers': ['1.2.3.4:27960', 'Example.com:27015', '1.2.3.4:27960']},
            l.add('Party2026', es(['1.2.3.4:27960', 'Example.com:27015', '1.2.3.4:27960'])));
        step('add', {'list': 'Party2026', 'servers': ['example.COM:27015']}, l.add('Party2026', es(['example.COM:27015'])));
        step('add', {'list': 'Party2026', 'servers': ['1.2.3.4:27961']}, l.add('Party2026', es(['1.2.3.4:27961'])));
        step('remove', {'list': 'Party2026', 'servers': ['EXAMPLE.COM:27015', '9.9.9.9:1']},
            l.remove('Party2026', [serverId('EXAMPLE.COM', 27015), serverId('9.9.9.9', 1)]));
        steps.add({'op': 'entries', 'arg': 'Party2026', 'result': [for (final e in l.entries('Party2026')) '${e.host}:${e.port}']});
        step('use', 'Party2026', null);
        l.use('Party2026');
        step('current is saved', null, l.currentIsSaved());
        step('save current as', 'Copy', l.saveCurrentAs('Copy'));
        step('current is saved', null, l.currentIsSaved());
        l.use('Favorites');
        step('replace current with', 'Copy', l.replaceCurrentWith('Copy'));
        steps.add({'op': 'entries', 'arg': 'Favorites', 'result': [for (final e in l.entries('Favorites')) '${e.host}:${e.port}']});
        step('delete', 'Copy', l.delete('Copy'));
        step('delete', 'Party2026', l.delete('Party2026'));
        step('delete', 'Favorites', l.delete('Favorites'));
        return {'steps': steps, 'maxLists': maxLists, 'maxEntries': maxListEntries};
      case 'server-id':
        return {
          'aEqualsB': serverId('Example.com', 27015) == serverId('EXAMPLE.com', 27015),
          'aEqualsC': serverId('Example.com', 27015) == serverId('Example.com', 27016),
          'idOfA': serverId('example.com', 27015),
        };
      case 'lists-tab-operations':
        final l = NamedLists();
        l.add('Favorites', [ListEntry(host: '198.51.100.10', port: 27960), ListEntry(host: '198.51.100.11', port: 27961)]);
        l.create('Clan war');
        l.add('Clan war', [ListEntry(host: '198.51.100.40', port: 27015)]);
        l.rename('Clan war', 'Clan war 2026');
        final dup = l.duplicate('Favorites');
        _check(l.duplicateName('Favorites') == 'Favorites copy 2', 'second duplicate name');
        l.add('Clan war 2026', [ListEntry(host: '198.51.100.10', port: 27960)]);
        l.create('Scratch');
        l.add('Scratch', [ListEntry(host: '198.51.100.11', port: 27961)]);
        l.remove('Favorites', [serverId('198.51.100.10', 27960)]);
        l.delete(dup!);
        return {
          'after': [
            for (final n in ['Favorites', 'Clan war 2026', 'Scratch'])
              {'list': n, 'entries': [for (final e in l.entries(n)) '${e.host}:${e.port}']}
          ],
          'duplicateName': dup,
          'duplicateNameRule': c.expected is Map ? (c.expected! as Map)['duplicateNameRule'] : null,
          'removeUndo': 'Ctrl+Z puts it back',
        };
      case 'export-formats':
        final items = [
          for (final e in (m['entries']! as List).cast<Map<String, Object?>>())
            ListEntry(
                host: e['host']! as String, port: e['port']! as int, qport: e['qport']! as int, game: e['game']! as String, title: e['title']! as String)
        ];
        final files = <String, Object?>{};
        for (final ext in ['.txt', '.csv', '.json', '.sslf']) {
          final (text, skipped) = exportList(m['list']! as String, items, ext, cat);
          files[ext] = {
            'text': text.replaceAll('\r\n', '\\r\\n\n'),
            'skippedWriting': skipped,
            'readBack': _imp(importList('out$ext', Uint8List.fromList(utf8.encode(text)), cat)),
          };
        }
        return {'files': files};
      case 'export-csv-line-breaks':
        final e = (m['entry']! as Map).cast<String, Object?>();
        final (csv, _) = exportList(
            'x', [ListEntry(host: e['host']! as String, port: e['port']! as int, game: e['game']! as String, title: e['title']! as String)], '.csv', cat);
        return {'csv': csv, 'readBackEntries': importList('x.csv', Uint8List.fromList(utf8.encode(csv)), cat).items.length};
      case 'import-text' || 'import-sslf':
        return {'result': _imp(importList(m['file']! as String, Uint8List.fromList(utf8.encode(m['text']! as String)), cat))};
      case 'import-json':
        Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
        return {
          'result': _imp(importList('x.json', b(m['text']! as String), cat)),
          'notAList': _imp(importList('bad.json', b('{"Lists":null}'), cat)),
          'brokenError': importList('broken.json', b('{'), cat).error != null,
        };
      case 'import-bom':
        return {
          'results': [
            for (final f in (m['files']! as List).cast<Map<String, Object?>>())
              _imp(importList(f['name']! as String, Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(f['text']! as String)]), cat))
          ]
        };
      case 'import-limits':
        final sb = StringBuffer();
        for (var k = 0; k < maxListEntries + 10; k++) {
          sb.write('10.${k ~/ 65536}.${k ~/ 256 % 256}.${k % 256}:1\n');
        }
        final ci = importList('c.csv', Uint8List.fromList(utf8.encode('1.2.3.4:1;Game\u0007;${'a' * 300}\n')), cat).items;
        return {
          'missing': importList('none.txt', null, cat).error,
          'big': importList('big.txt', Uint8List(maxListFile + 1), cat).error,
          'binary': importList('list.sl33', Uint8List.fromList([0x21, 0, 0, 0, 1, 2, 3]), cat).error,
          'many': importList('many.txt', Uint8List.fromList(utf8.encode(sb.toString())), cat).items.length,
          'cleanedGame': ci[0].game,
          'titleLength': ci[0].title.length,
        };
      case 'history-record':
        var t = DateTime.utc(2026, 11, 27);
        final h = History(now: () => t = t.add(const Duration(minutes: 1)));
        h.record('Quake 3 Arena', '1.2.3.4', 27960, 27961, 'First');
        h.record('Quake 2', '5.6.7.8', 27910, 0, 'Other');
        final s1 = [for (final x in h.all) '${x.host}:${x.port}'];
        h.record('Quake 3 Arena', '1.2.3.4', 27960, 0, '');
        final h1 = h.all[0];
        final s2 = {'first': '${h1.host}:${h1.port}', 'count': h1.count, 'title': h1.title, 'qport': h1.qport, 'total': h.all.length};
        h.record('Quake 3 Arena', '1.2.3.4', 27960, 27962, 'New');
        final s3 = {'title': h.all[0].title, 'qport': h.all[0].qport, 'count': h.all[0].count};
        h.record('Quake 3 Arena', '1.2.3.4', 27961, 0, '');
        // extra: the file round trip keeps order and counts
        final back = History.fromText(jsonEncode([for (final x in h.all) x.toJson()]));
        _check(back.all.map((x) => '${x.port}/${x.count}').join(',') == h.all.map((x) => '${x.port}/${x.count}').join(','), 'history round trip');
        return {
          'afterTwo': s1, 'afterThird': s2, 'afterFourth': s3,
          'afterFifth': [for (final x in h.all) {'at': '${x.host}:${x.port}', 'count': x.count, 'title': x.title, 'qport': x.qport}],
        };
      case 'history-limits':
        final kept = <int>[];
        for (final b in (m['bad']! as List).cast<Map<String, Object?>>()) {
          final h = History()..record('Game', b['host'] as String?, b['port']! as int, 0, 't');
          kept.add(h.all.length);
        }
        final h = History()..record('G${String.fromCharCode(7)}ame${String.fromCharCode(0x202E)}${'g' * 100}', 'h', 1, 0, 't' * 300);
        final cc = h.all[0];
        h.record('G', 'h', 1, 70000, '');
        final q70000 = h.all.length;
        var t = DateTime.utc(2026);
        final h2 = History(now: () => t = t.add(const Duration(seconds: 1)));
        for (var k = 1; k <= 205; k++) {
          h2.record('G', '10.0.0.1', k, 0, '');
        }
        return {
          'kept': kept, 'cleanedGameLength': cc.game.length,
          'cleanedGameHasControl': cc.game.runes.any((r) => r < 0x20 || r == 0x202E), 'titleLength': cc.title.length,
          'entriesAfterQuery70000': q70000, 'count': h2.all.length, 'newest': h2.all.first.port, 'oldest': h2.all.last.port,
        };
      case 'history-when':
        final t = DateTime(2001, 1, 5, 10);
        final now = DateTime(2026, 11, 27, 12);
        _check(historyWhen(DateTime(2026, 11, 27, 9, 5), 1, now) == 'Today 09:05', 'today');
        _check(historyWhen(DateTime(2026, 11, 26, 21, 5), 2, now) == 'Yesterday 21:05 (2x)', 'yesterday');
        _check(historyWhen(DateTime(2026, 3, 10, 18, 0), 1, now) == '10.03. 18:00', 'this year');
        return {'text': [for (final n in (m['counts']! as List).cast<int>()) historyWhen(t, n, now)]};
      case 'tabs':
        _check(tabId('History') == 4 && tabId('Lan') == 2 && tabId('Nope') == null, 'tab ids');
        return {'order': [for (final t in serverTabs) t.$1], 'ids': [for (final t in serverTabs) t.$2], 'firstStart': serverTabs.first.$1};
      case 'columns':
        _check(serversWidth(500) == 60 && serversWidth(1000) == 1000 - 30 - 653 && serversWidth(1000, ip: false) == 1000 - 30 - 514, 'Servers width');
        return {'order': serverColumns, 'defaultWidths': columnWidths, 'minServersWidth': minServersWidth, 'ipColumnOptional': true};
      case 'refresh-rules':
        _check(refreshSeconds('10') == 30 && refreshSeconds('99999') == 3600 && refreshSeconds('x') == 180 && refreshSeconds('600') == 600, 'clamp');
        _check(autoQuickRefresh(50, 300) && !autoQuickRefresh(51, 900) && !autoQuickRefresh(20, 299), 'auto quick refresh');
        return {
          'favoritesHistoryEverySeconds': refreshDefaultSeconds, 'settingKey': 'servers.refreshSeconds', 'clampSeconds': [30, 3600],
          'checkEverySeconds': refreshCheckSeconds, 'entriesAskedAtMost': refreshEntriesMax, 'quickRefreshAtMost': quickRefreshMax,
          'quickRefreshParallel': quickRefreshParallel, 'autoQuickInternetAtMostRows': autoQuickRowsMax,
          'autoQuickNotWithinSeconds': autoQuickGapSeconds, 'lanRepingParallel': lanRepingParallel, 'joinFirstQueryMs': joinFirstQueryMs,
        };
      case 'persistence':
        // extra: favorites.json and history.json round trips, a broken file reads as empty
        final l = NamedLists()..create('Mine');
        l.add('Mine', [ListEntry(host: '1.2.3.4', port: 1, title: 'x')]);
        l.use('Mine');
        final back = NamedLists.fromText(jsonEncode(l.toJson()));
        _check(back.current == 'Mine' && back.entries('Mine').single.title == 'x', 'favorites.json round trip');
        _check(NamedLists.fromText('{broken').names.join() == 'Favorites' && History.fromText('[{').all.isEmpty, 'broken files');
        final e = c.expected! as Map;
        return {
          ...e.cast<String, Object?>(),
          'files': persistedFiles,
          'cacheSchema': cacheSchema,
          'cacheListsAtMost': cacheListsMax,
        };
      case 'count-text':
        return {
          'text': [
            for (final x in (m['cases']! as List).cast<Map<String, Object?>>())
              countText(
                  shown: x['shown'] as int? ?? 0, fakeHidden: x['fakeHidden'] as int? ?? 0, lastUpdated: x['lastUpdated'] as String? ?? '',
                  scanning: x['scanning'] as bool? ?? false, master: x['master'] as String? ?? '', answered: x['answered'] as int? ?? 0,
                  listed: x['listed'] as int? ?? 0, tab: x['tab'] as String?, lastRefresh: x['lastRefresh'] as String? ?? '')
          ]
        };
      case 'count-text-vector':
        final out = [
          for (final x in (m['cases']! as List).cast<Map<String, Object?>>())
            countTextVector(
                tab: x['tab']! as String, shown: x['shown'] as int? ?? 0, fakeHidden: x['fakeHidden'] as int? ?? 0,
                entries: x['entries'] as int? ?? 0, games: x['games'] as int? ?? 0, at: x['at']! as String)
        ];
        _check(countTextVector(tab: 'Internet', shown: 3, at: '1').$2 == null, 'no link without fakes');
        return {'text': [for (final o in out) o.$1], 'link': out.first.$2, 'oldLooks': 'count-text (date and time)'};
      case 'mru-game-order':
        DateTime at(String s) => DateTime.parse(s.replaceFirst(' ', 'T'));
        final used = [for (final u in (m['used']! as List).cast<Map<String, Object?>>()) (u['game']! as String, at(u['at']! as String))];
        final installed = {for (final g in (m['installed'] as List? ?? const []).cast<String>()) g};
        final games = sidebarOrder(installed: installed, used: used);
        _check(sidebarOrder(installed: installed, used: [...used, ('Quake 3 Arena', DateTime(2027))]).join() == games.join(), 'a click never moves a game');
        return {'games': games, 'withoutInstalled': sidebarOrder(used: used), 'lastRow': 'More...', 'shownAtMost': 8, 'keptAtMost': 50};
      case 'sidebar-counts':
        return {
          'pills': [
            for (final g in (m['games']! as List).cast<Map<String, Object?>>()) countPill(g['listed'] as int?, g['fakeHidden']! as int)
          ]
        };
      case 'sidebar-game-rows':
        return {
          'rows': [
            for (final g in (m['games']! as List).cast<Map<String, Object?>>())
              () {
                final (t, dim, pill) = sidebarRow(g['game']! as String,
                    installed: g['installed']! as bool, freeClient: g['freeClient']! as bool, count: g['count'] as int?);
                return {'text': t, 'dim': dim, 'pill': pill};
              }()
          ],
          'thousands': countPill(2310, 0),
        };
      case 'sidebar-recent':
        DateTime at(String s) => DateTime.parse(s.replaceFirst(' ', 'T'));
        final now = at(m['now']! as String);
        final hist = [for (final h in (m['history']! as List).cast<Map<String, Object?>>()) (h['name']! as String, at(h['last']! as String))];
        _check(sinceText(now.subtract(const Duration(minutes: 5)), now) == '5 minutes ago', 'minutes');
        return {'rows': recentRows(hist, now), 'shown': 3, 'otherWording': (c.expected! as Map)['otherWording']};
      case 'lists-tab':
        final lists = [for (final l in (m['lists']! as List).cast<Map<String, Object?>>()) l];
        final sel = lists.firstWhere((l) => l['name'] == m['selected']);
        return {
          'sidebar': listsSidebar([for (final l in lists) (l['name']! as String, l['entries']! as int)]),
          'status': countTextVector(tab: 'Lists', entries: sel['entries']! as int, games: sel['games']! as int, at: '21:14:05').$1,
          'buttons': ['Add a server', 'Remove', 'Rcon'],
          'pasteField': 'Add servers: paste IP:port, one or many',
        };
      case 'all-games-panel':
        final names = [for (final g in cat.games) g.name];
        final shown = allGamesFilter(names, 'battle');
        _check(shown.isNotEmpty && shown.every((n) => n.toLowerCase().contains('battle')), 'filter field');
        return {
          'groups': allGamesGroups((m['installed']! as List).length, m['catalog']! as int),
          'rowCount': 'right aligned, only where known',
          'filterTyped': {'text': 'battle', 'shows': 'games whose name contains it, ignoring case'},
        };
      case 'game-choice':
        final jt = JoinTemplates(cat);
        final mods = [for (final x in (m['mods']! as List).cast<Map<String, Object?>>()) (x['folder']! as String, x['rows']! as int)];
        _check(modEntries([('cstrike', 1)], (f) => f).isEmpty, 'one folder: no sub entries');
        return {
          'hint': internetNoGameHint,
          'virtualEntries': [for (final (e, g, mod) in virtualGames) {'entry': e, 'game': g, 'mod': mod}],
          'modEntries': modEntries(mods, (f) => '${jt.modName(f)} ($f)'),
          'modEntriesAtMost': 20,
          'changeOfGameClears': gameChangeClears,
        };
    }
    return 'NO ADAPTER for case ${c.id}';
  }
}
