// Rcon band faults a user meets at once: a lost connection, Disconnect while connecting, a selection that moves to
// another player when the list is read again.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'rcon_controller_test.dart' show row;
import 'support.dart';

/// A fake server whose answers the test can hold back or turn into a lost connection.
class _Link extends FakeRcon {
  _Link(super.password, super.protocol);
  bool lost = false;
  bool closed = false;
  Completer<void>? gate;
  Completer<void>? versionGate;

  @override
  Future<String> version() async {
    await versionGate?.future;
    return super.version();
  }

  @override
  Future<String> connect() async {
    await gate?.future;
    return super.connect();
  }

  @override
  Future<String> exec(String command) async {
    if (lost) {
      throw const RconError('The connection to the server was lost.');
    }
    return super.exec(command);
  }

  @override
  void close() => closed = true;
}

void main() {
  late MemStore store;
  late List<_Link> links;
  Completer<void>? hold;
  Completer<void>? holdVersion;

  RconController controller() => RconController(
    catalog: catalog,
    store: store,
    open: (host, port, pw, set, {user = ''}) {
      final l = _Link(pw, set.protocol)..gate = hold
        ..versionGate = holdVersion;
      links.add(l);
      return l;
    },
  );

  setUp(() {
    store = MemStore();
    links = <_Link>[];
    hold = null;
    holdVersion = null;
  });

  test('12 R18c: a lost connection ends the session: off, the sentence stays in the status, lists cleared, no silent login again', () async {
    final c = controller()
      ..follow(row('Red Rail Arena', '127.0.0.1', 27960, 'Quake 3 Arena'))
      ..password = 'secret';
    await c.connect();
    expect(c.connected, isTrue);
    expect(c.players, isNotEmpty);
    links.single.lost = true;
    await c.send('say hi');
    expect(c.state, RconState.off, reason: 'the band says Connect again, the command line is disabled (R18b)');
    expect(c.status, 'The connection to the server was lost.');
    expect(c.statusBad, isTrue);
    expect(c.players, isEmpty);
    expect(links.single.closed, isTrue);
  });

  test('12 R18d: Disconnect while Connecting ends the attempt: the late answer is dropped, nothing is remembered', () async {
    final c = controller()
      ..follow(row('Red Rail Arena', '127.0.0.1', 27960, 'Quake 3 Arena'))
      ..password = 'secret'
      ..remember = true;
    final gate = hold = Completer<void>();
    final f = c.connect();
    await Future<void>.delayed(Duration.zero);
    expect(c.state, RconState.connecting);
    final first = links.single;
    c.disconnect();
    gate.complete();
    await f;
    expect(c.state, RconState.off, reason: 'the user pressed Disconnect');
    expect(c.connected, isFalse);
    expect(first.closed, isTrue, reason: 'the attempt\'s link is closed');
    expect(c.passwords.get('127.0.0.1', 27960), isNull, reason: 'a cancelled attempt stores no password');
  });

  test('12 R18e: a command typed while the version is read after Connect waits and is then sent, not dropped', () async {
    final gate = holdVersion = Completer<void>();
    final c = controller()
      ..follow(row('Red Rail Arena', '127.0.0.1', 27960, 'Quake 3 Arena'))
      ..password = 'secret';
    final connecting = c.connect();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(c.connected, isTrue);
    expect(c.busy, isTrue, reason: 'the version is still being read');
    final typed = c.send('say hi');
    await Future<void>.delayed(Duration.zero);
    expect(links.single.sent, isNot(contains('say hi')), reason: 'one command at a time');
    expect(c.console.lines, contains('> say hi'), reason: 'shown at once');
    gate.complete();
    await connecting;
    await typed;
    expect(links.single.sent, contains('say hi'));
  });

  testWidgets('12 R25a: the selected player stays the same player when the list is read again; Kick acts on that one', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[1]);
    await pumpApp(
      tester,
      m,
      ui: UiSettings(m.settings)..setInfo(false),
      store: MemStore(),
      rconOpen: (host, port, pw, set, {user = ''}) {
        final l = _Link(pw, set.protocol);
        links.add(l);
        return l;
      },
    );
    Finder inBand(Finder f) => find.descendant(of: find.byType(RconBand), matching: f);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('Players')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('Hex')));
    await tester.pump();
    // a player joined in front of both: Hex moves one row down
    links.last.statusText = '${FakeRcon.status.split('\n').take(2).join('\n')}\n'
        '  5    10   20 Zed                   0 203.0.113.99:27960     1111 25000\n'
        '${FakeRcon.status.split('\n').skip(2).join('\n')}';
    await tester.tap(inBand(find.text('Refresh')));
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('Zed')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('rcon:kick')));
    await tester.pump();
    expect(find.text('Kick Hex from Server 1?'), findsOneWidget, reason: 'the selection followed Hex, not the row number');
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('13 S65 12 R22: map names and player names the server sends are shown as they are in any language', (tester) async {
    addTearDown(() => Lang.use('English', const <String, String>{}));
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[1]);
    await pumpApp(
      tester,
      m,
      ui: UiSettings(m.settings),
      store: MemStore(),
      rconOpen: (host, port, pw, set, {user = ''}) {
        final l = _Link(pw, set.protocol);
        links.add(l);
        return l;
      },
    );
    Lang.use('German', const <String, String>{'q3dm6': 'UEBERSETZT', 'Hex': 'UEBERSETZT'});
    Finder inBand(Finder f) => find.descendant(of: find.byType(RconBand), matching: f);
    await tester.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('rcon:password')), 'secret');
    await tester.tap(find.byKey(const ValueKey<String>('rcon:connect')));
    await tester.pump();
    await tester.pump();
    await tester.tap(inBand(find.text('Maps')));
    await tester.pump();
    await tester.pump();
    expect(inBand(find.text('q3dm6')), findsOneWidget, reason: 'a map name is data');
    expect(inBand(find.text('UEBERSETZT')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
