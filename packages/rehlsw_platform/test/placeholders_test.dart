// 13 S61a: entries with placeholders in the language files.
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  Placeholders of(List<String> lines) => Placeholders(Languages.parse(lines));

  test('13 S61a a built text matches its entry; the parts go in as they are', () {
    final p = of(['{n} servers   Last updated: {time} => {n} Server   Zuletzt aktualisiert: {time}', 'Kick {player}? => {player} rauswerfen?']);
    expect(p.translate('20 servers   Last updated: 09:05'), '20 Server   Zuletzt aktualisiert: 09:05');
    expect(p.translate('Kick ^1Bob {n}?'), '^1Bob {n} rauswerfen?', reason: 'a value with braces is never read as a placeholder');
    expect(p.translate('Kick ?'), ' rauswerfen?', reason: 'a placeholder may stand for no text');
    expect(p.translate('Ban Bob?'), isNull);
  });

  test('13 S61a the order of the placeholders may change; a value may span lines', () {
    final p = of(['Change the level of {server} to {map}? => Karte von {server} auf {map} wechseln?', '{game} is not in your games yet.\\nAdd it. => {game} fehlt noch.\\nHinzufuegen.']);
    expect(p.translate('Change the level of Frag Fest to q3dm17?'), 'Karte von Frag Fest auf q3dm17 wechseln?');
    expect(p.translate('Quake\nIII is not in your games yet.\nAdd it.'), 'Quake\nIII fehlt noch.\nHinzufuegen.');
  });

  test('13 S61a a translation without exactly the placeholders of its English is no entry', () {
    final p = of([
      'Kick {player}? => Spieler rauswerfen?',
      'Ban {player}? => {name} sperren?',
      'Lift {a} and {b} => {a} {a}',
      '{x} => nur {x}',
      'Copied {n} addresses => {n} Adressen kopiert ({n})',
    ]);
    expect(p.translate('Kick Bob?'), isNull);
    expect(p.translate('Ban Bob?'), isNull);
    expect(p.translate('Lift x and y'), isNull);
    expect(p.translate('anything'), isNull, reason: 'an entry needs a fixed letter');
    expect(p.translate('Copied 3 addresses'), '3 Adressen kopiert (3)', reason: 'a placeholder may repeat in the translation');
  });

  test('13 S61a more fixed characters win, then the earlier line; spaces around the text stay', () {
    final p = of(['{n} servers => {n} Server', '{n} servers hidden => {n} Server ausgeblendet', 'Server {name} => A {name}', 'Server {x} => B {x}']);
    expect(p.translate('3 servers hidden'), '3 Server ausgeblendet');
    expect(p.translate('3 servers'), '3 Server');
    expect(p.translate('Server one'), 'A one');
    expect(p.translate('   3 servers  '), '   3 Server  ');
  });

  test('13 S61a {n} and {n2} stand for a number, other names for any text', () {
    final p = of(['{n} servers => {n} Server', '{n} of {n2} servers answered => {n} von {n2} Servern antworten', 'Asking {master} => Frage {master}']);
    expect(p.translate('1,024 servers'), '1,024 Server');
    expect(p.translate('Refresh servers'), isNull, reason: 'a word is no number');
    expect(p.translate('3 of 40 servers answered'), '3 von 40 Servern antworten');
    expect(p.translate('Asking master.example.org'), 'Frage master.example.org');
  });

  test('13 S61a at most 500 placeholder entries are used, the first ones', () {
    final p = of([for (var i = 0; i < 600; i++) 'item$i {n} => Teil$i {n}']);
    expect(p.translate('item499 7'), 'Teil499 7');
    expect(p.translate('item500 7'), isNull);
    expect(of(['Plain text => Text']).isEmpty, isTrue);
  });
}
