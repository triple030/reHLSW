// 05 L21a: old list files import: the reference tool's .slNN (real files of its install, see
// docs/reference/DATA-ORIGINS.md), Half-Life favsvrs.dat and Steam serverbrowser_hist.vdf.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List fixture(String n) => File('test/fixtures/old_lists/$n').readAsBytesSync();

void main() {
  final cat = shippedCatalog();

  test('sl33 and sl32: every server with its host as written, port and name', () {
    for (final f in ['official.sl33', 'official.sl32']) {
      final r = importList(f, fixture(f), cat);
      expect(r.error, isNull, reason: f);
      expect(r.items.length, 11, reason: f);
      expect('${r.items[0].host}:${r.items[0].port}', 'hlsw.hl.gsrv.de:27015', reason: 'a host name stays a name');
      expect(r.items[0].title, '#hlsw - dust2 only [1.6] - no plugins');
      expect('${r.items[2].host}:${r.items[2].port}', '79.133.39.109:27100');
      expect(r.items[9].host, 's5.hlsw.org');
    }
    final one = importList('serverlist.sl33', fixture('serverlist.sl33'), cat);
    expect([for (final e in one.items) '${e.host}:${e.port} ${e.title}'], ['10.0.2.2:27023 Berlin HLDM']);
    expect(importList('lan.sl33', fixture('lan.sl33'), cat).items, isEmpty);
  });

  test('a broken or cut sl33 is refused with a reason, never read past its end', () {
    final good = fixture('official.sl33');
    for (final bad in [Uint8List.fromList([0x21, 0, 0, 0, 1, 2, 3, 4]), Uint8List.sublistView(good, 0, good.length - 7)]) {
      final r = importList('list.sl33', bad, cat);
      expect(r.error, 'Could not read the list file of the reference tool.');
      expect(r.items, isEmpty);
    }
  });

  test('Half-Life favsvrs.dat: every server block, the favorite flag means nothing', () {
    const dat = '{\n\tserver\n\t{\n\t\t"address" "203.0.113.5"\n\t\t"port" "27015"\n\t\t"name" "Berlin CS 1.5"\n\t\t"protocol" "46"\n\t\t"favorite" "0"\n\t}\n'
        '\tserver\n\t{\n\t\t"address" "203.0.113.6"\n\t\t"port" "27016"\n\t\t"name" "Sven Co-op"\n\t}\n'
        '\tserver\n\t{\n\t\t"address" "not an address"\n\t\t"port" "x"\n\t}\n}\n';
    final r = importList('favsvrs.dat', Uint8List.fromList(latin1.encode(dat)), cat);
    expect(r.error, isNull);
    expect([for (final e in r.items) '${e.host}:${e.port} ${e.title}'], ['203.0.113.5:27015 Berlin CS 1.5', '203.0.113.6:27016 Sven Co-op']);
    expect(r.items[0].game, 'Half-Life (WON)', reason: 'protocol 46 is WON');
    expect(r.items[1].game, '', reason: 'no protocol, no guess');
    expect(r.skipped, 1, reason: 'the block without an address is counted');
    expect(importList('other.dat', Uint8List.fromList(utf8.encode('hello')), cat).error, 'Not a Half-Life favorites file.');
  });

  test('Steam serverbrowser_hist.vdf: the favorites (not the history); a name that is the address is no title', () {
    const vdf = '"Filters"\n{\n\t"favorites"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"name"\t\t"203.0.113.7:27015"\n\t\t\t"address"\t\t"203.0.113.7:27015"\n'
        '\t\t\t"appid"\t\t"0"\n\t\t}\n\t\t"2"\n\t\t{\n\t\t\t"name"\t\t"My server"\n\t\t\t"address"\t\t"203.0.113.8:27016"\n\t\t\t"appid"\t\t"0"\n\t\t}\n\t}\n'
        '\t"history"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"address"\t\t"198.51.100.9:27015"\n\t\t}\n\t}\n}\n';
    final r = importList('serverbrowser_hist.vdf', Uint8List.fromList(utf8.encode(vdf)), cat);
    expect(r.error, isNull);
    expect([for (final e in r.items) '${e.host}:${e.port}|${e.title}'], ['203.0.113.7:27015|', '203.0.113.8:27016|My server']);
  });

  test('key values deeper than 8 or unbalanced are refused', () {
    final deep = '"a" ${'{ "b" ' * 12}${'}' * 12} }';
    expect(importList('x.vdf', Uint8List.fromList(utf8.encode(deep)), cat).error, 'Not a Steam favorites file.');
    expect(importList('x.dat', Uint8List.fromList(utf8.encode('{ server { "address" ')), cat).error, 'Not a Half-Life favorites file.');
  });

  test('Steam favorites import ignores overflowing appid in catalog onlineSource without throwing', () {
    final custom = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - big.yml\n',
      'games/big.yml': '''
games:
  bigapp:
    title: Big App
    query:
      family: goldsrc
    masters: valve:appid=999999999999999999999999999
''',
    }));
    const vdf = '"Filters"\n{\n\t"favorites"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"name"\t\t"Test"\n\t\t\t"address"\t\t"203.0.113.9:27015"\n\t\t\t"appid"\t\t"10"\n\t\t}\n\t}\n}\n';
    final rows = readSteamFavorites(vdf, custom);
    expect(rows, isNotNull);
    expect(rows, hasLength(1));
    expect(rows!.single.host, '203.0.113.9');
  });
}
