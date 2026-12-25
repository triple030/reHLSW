import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

// 05 L15a: names with umlauts and accents sort with their base letter (games, servers, library titles).
void main() {
  test('sortFold takes letters to their base', () {
    expect(sortFold('Ödland'), 'odland');
    expect(sortFold('Écrasé'), 'ecrase');
    expect(sortFold('Straße'), 'strasse');
    expect(sortFold('Łódź'), 'lodz');
    expect(sortFold('Quake 3'), 'quake 3');
    expect(sortFold('Сервер'), 'сервер');
  });

  test('game names', () {
    expect(orderGames(['Zork Arena', 'Ödland', 'Opposing Force', 'Avalon', 'Élite Force']),
        ['Avalon', 'Élite Force', 'Ödland', 'Opposing Force', 'Zork Arena']);
  });

  test('server names in the Servers column', () {
    final c = Catalog.build(DirCatalogFiles('../../data'));
    ServerRow row(String name, int no) => ServerRow(host: '10.0.0.$no', port: 27960, name: name, game: 'Quake 3 Arena', no: no);
    final rows = [row('Zürich Frag', 1), row('Über Server', 2), row('Alpha', 3), row('Uber Ultra', 4), row('Zebra', 5)];
    expect([for (final r in sortRows(rows, 'servers', true, c)) r.name], ['Alpha', 'Über Server', 'Uber Ultra', 'Zebra', 'Zürich Frag']);
  });
}
