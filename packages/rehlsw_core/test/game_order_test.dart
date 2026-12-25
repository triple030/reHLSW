// L14: game names in list order; a roman numeral after a word counts as its number, a leading word is a word.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('Quake II after Quake, before Quake 3; V Rising by its letter', () {
    expect(orderGames(['V Rising', 'Quake 3 Arena', 'Quake II', '7 Days to Die', 'Quake', 'Battlefield V', 'Battlefield 1942']), [
      '7 Days to Die',
      'Battlefield 1942',
      'Battlefield V',
      'Quake',
      'Quake II',
      'Quake 3 Arena',
      'V Rising',
    ]);
  });
}
