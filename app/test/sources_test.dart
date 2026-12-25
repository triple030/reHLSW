import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/servers/sources_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/scroll_lane.dart' show LaneBar;
import 'package:rehlsw_core/rehlsw_core.dart' show SourceSeen;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart' show faces;
import 'support.dart';

void main() {
  test('sources of a game: the shared dpmaster list for Quake 3, the own hosts of a dp source (03 rule 65)', () {
    final m = model();
    expect(m.sourcesOf(q3), catalog.masterLists['dpmaster']!.map((h) => h.split('/').first).toList());
    expect(m.sourcesOf('Wolfenstein - Enemy Territory'), ['etmaster.idsoftware.com', 'master.etlegacy.com', 'master0.etmaster.net']);
    expect(m.sourcesOf('Counter-Strike 2').first, 'Steam');
    expect(m.sourcesOf('Counter-Strike 2').every((s) => !s.contains(':')), isTrue, reason: 'steam master hosts strip port suffixes so they match SourceSeen names');
  });

  test('Steam source shows Querying during scan when static feed is active without an API key', () async {
    final hold = Completer<void>();
    final net = FakeNet()
      ..stream = true
      ..hold = hold;
    final m = model(net: net);
    m.hasSteamKey = () => false;
    m.hasFeedUrl = () => true;
    m.chooseGame('Counter-Strike 1.6');
    await pumpEventQueue();
    expect(m.sourceRows('Counter-Strike 1.6').firstWhere((r) => r.name == 'Steam').by, 'Querying...');
    hold.complete();
    await pumpEventQueue();
    m.dispose();
  });

  test('a source switched off is kept per game and handed to the core with the full source text (03 rule 65)', () async {
    const et = 'Wolfenstein - Enemy Territory';
    final net = FakeNet();
    final m = model(net: net);
    m.setSourceOn(et, 'etmaster.idsoftware.com', false);
    expect(m.settings.get('lists.off.$et'), 'etmaster.idsoftware.com');
    m.chooseGame(et);
    await pumpEventQueue();
    expect(net.lastOff, {'etmaster.idsoftware.com'});
    expect(net.lastSource, catalog.byName(et)!.onlineSource, reason: 'the core leaves the source out, also of shared lists');
    m.setSourceOn(et, 'etmaster.idsoftware.com', true);
    await m.refreshAll();
    expect(net.lastOff, isEmpty);
  });

  test('source rows: count, fakes and provider of the last scan; switched off ones and the names not seen kept (03 rule 65)', () async {
    final net = q3Net()
      ..sources = const [
        SourceSeen('master.ioquake3.org', 18, 'direct', 12),
        SourceSeen('dpmaster.deathmask.net', 14, 'both'),
        SourceSeen('master.maverickservers.com', 9, 'direct'),
        SourceSeen('master.quake3arena.com', 0, 'no answer'),
        SourceSeen('master0.excessiveplus.net', 0, 'off'),
        SourceSeen('extra.example.net', 3, 'direct'),
        SourceSeen('Steam', 0, 'refused'),
      ];
    final m = model(net: net);
    expect([for (final r in m.sourceRows(q3)) '${r.name}|${r.listed}|${r.fakes}|${r.by}'], [
      for (final s in m.sourcesOf(q3)) '$s|||',
    ], reason: 'before a scan: names only, in the catalog order');
    m.setSourceOn(q3, 'master0.excessiveplus.net', false);
    m.chooseGame(q3);
    await pumpEventQueue();
    expect([for (final r in m.sourceRows(q3)) '${r.name}|${r.listed}|${r.fakes}|${r.by}'], [
      'master.ioquake3.org|18|12|Master',
      'dpmaster.deathmask.net|14||Both',
      'master.maverickservers.com|9||Master',
      'extra.example.net|3||Master',
      'master.quake3arena.com|0||No answer',
      'Steam|0||Key refused',
      'master0.excessiveplus.net|-||Off',
    ]);
  });

  testWidgets('Sources window: game, switch, every source with its tick, the note of the last scan, Close', (t) async {
    final net = q3Net()
      ..sources = const [
        SourceSeen('master.ioquake3.org', 18, 'direct', 12),
        SourceSeen('master.maverickservers.com', 9, 'direct'),
        SourceSeen('master.quake3arena.com', 0, 'no answer'),
      ];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    // the test font is wide: room for the whole button row
    t.view.physicalSize = const Size(1900, 900);
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('button:sources')));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('sources-window')), findsOneWidget);
    // the old app's column title in every skin (parity)
    expect(find.text('Provided by'), findsOneWidget);
    expect(find.text('Fetched via'), findsNothing);
    for (final s in m.sourcesOf(q3)) {
      expect(find.byKey(ValueKey<String>('source:$s')), findsOneWidget);
    }
    expect(find.text('87 asked, 82 answered, 65 fake, 20 in the list'), findsOneWidget);
    // Listed, Fake and Fetched via of the last scan; "No answer" in red
    final row = find.byKey(const ValueKey<String>('source:master.ioquake3.org'));
    expect(find.descendant(of: row, matching: find.text('18')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('12')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Master')), findsWidgets);
    final silent = find.byKey(const ValueKey<String>('source:master.quake3arena.com'));
    final no = t.widget<Label>(find.descendant(of: silent, matching: find.byWidgetPredicate((w) => w is Label && w.text == 'No answer')));
    expect(no.color, RehlswColors.dark.pingBad);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('source:master.maverickservers.com')), matching: find.text('Master')), findsOneWidget);
    final first = m.sourcesOf(q3).first;
    await t.tap(find.byKey(ValueKey<String>('source-on:$first')));
    await t.pump();
    expect(m.sourcesOff(q3), {first.toLowerCase()});
    await t.tap(find.byKey(const ValueKey<String>('sources:close')));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('sources-window')), findsNothing);
  });

  test('Add a server preview: new, already there, needs a port, not an address (L16, L16a, L17)', () {
    final m = model();
    m.paste('198.51.100.1:27960');
    // 05 L16a: a bare name without a dot is a host only as the whole text of its line
    expect(addPreview(m, 'Favorites', '198.51.100.1:27960 198.51.100.2:27961:27962\nmyhost\nx:99999'), [
      '198.51.100.1:27960   already in Favorites',
      '198.51.100.2:27961:27962   new',
      'myhost   needs a port',
      'x:99999   not an address',
    ]);
    expect(addPreview(m, 'Favorites', '198.51.100.2:27961 myhost'), ['198.51.100.2:27961   new', 'myhost   not an address']);
  });

  testWidgets('Add a server adds into Favorites from the Internet tab', (t) async {
    final m = model(net: q3Net());
    await pumpApp(t, m);
    await t.tap(find.byKey(const ValueKey<String>('button:add')));
    await t.pump();
    await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('dialog-field')), matching: find.byType(EditableText)), '198.51.100.9:27960');
    await t.pump();
    expect(find.byKey(const ValueKey<String>('add-preview:198.51.100.9:27960   new')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Add')));
    await t.pump();
    expect(m.lists.entries('Favorites').single.host, '198.51.100.9');
    expect(m.tab, ServersTab.internet);
  });

  testWidgets('Sources window: idle never-scanned game still shows Not listed yet.', (t) async {
    final m = model(net: FakeNet());
    m.settings.set('srv.game.0', q3);
    final idle = model(net: FakeNet(), settings: m.settings);
    expect(idle.sourcesNote(q3), 'Not listed yet.');
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(width: 460, height: 390, child: SourcesWindow(model: idle, onClose: () {})),
      ),
    );
    expect(find.byKey(const ValueKey<String>('sources:note')), findsOneWidget);
    expect(find.text('Not listed yet.'), findsOneWidget);
  });

  testWidgets('Sources window (reHLSW skin): live Listed, Fake, Provided by and progress while scanning', (t) async {
    final hold = Completer<void>();
    final net = FakeNet(
      internet: {
        q3: [
          rec('One', '198.51.100.1', 27960),
          rec('Two', '198.51.100.2', 27960),
          rec('Three', '198.51.100.3', 27960),
          rec('Four', '198.51.100.4', 27960),
        ],
      },
    )
      ..stream = true
      ..hold = hold
      ..sources = const [
        SourceSeen('master.ioquake3.org', 18, 'direct', 2),
        SourceSeen('dpmaster.deathmask.net', 14, 'direct', 0),
        SourceSeen('master.quake3arena.com', 0, 'no answer'),
        SourceSeen('master0.excessiveplus.net', 0, 'querying'),
      ];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.pump(ServersModel.streamFlushEvery + const Duration(milliseconds: 50));
    expect(m.scanning, isTrue);

    await pumpApp(t, m, size: const Size(1900, 900));
    await t.tap(find.byKey(const ValueKey<String>('button:sources')));
    await t.pump();

    final win = find.byKey(const ValueKey<String>('sources-window'));
    expect(win, findsOneWidget);
    expect(find.descendant(of: win, matching: find.text('Not listed yet.')), findsNothing);
    expect(find.descendant(of: win, matching: find.text('Scanning: 2 of 4 servers')), findsOneWidget);

    final ioq3 = find.byKey(const ValueKey<String>('source:master.ioquake3.org'));
    expect(find.descendant(of: ioq3, matching: find.text('18')), findsOneWidget);
    expect(find.descendant(of: ioq3, matching: find.text('2')), findsOneWidget);
    expect(find.descendant(of: ioq3, matching: find.text('Master')), findsOneWidget);

    final pending = find.byKey(const ValueKey<String>('source:master0.excessiveplus.net'));
    expect(find.descendant(of: pending, matching: find.text('...')), findsOneWidget);
    expect(find.descendant(of: pending, matching: find.text('Querying...')), findsOneWidget);

    // Live updates while dialog stays open: fakes tick up, pending master answers, progress advances.
    net.emitSources(const [
      SourceSeen('master.ioquake3.org', 18, 'direct', 5),
      SourceSeen('dpmaster.deathmask.net', 14, 'direct', 1),
      SourceSeen('master0.excessiveplus.net', 7, 'direct', 0),
      SourceSeen('master.quake3arena.com', 0, 'no answer'),
    ]);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 220)));
    net.emitProgress(4, 3);
    await t.pump();

    expect(find.descendant(of: ioq3, matching: find.text('5')), findsOneWidget);
    expect(find.descendant(of: pending, matching: find.text('7')), findsOneWidget);
    expect(find.descendant(of: pending, matching: find.text('Master')), findsOneWidget);
    expect(find.descendant(of: win, matching: find.text('Scanning: 3 of 4 servers')), findsOneWidget);

    hold.complete();
    await t.pump();
    await t.pump();
    expect(m.scanning, isFalse);
    expect(find.descendant(of: win, matching: find.text('4 asked, 4 answered, 0 fake, 4 in the list')), findsOneWidget);
  });

  testWidgets('Sources window (2003 skin): live mid-scan counts and progress update while open', (t) async {
    final hold = Completer<void>();
    final net = FakeNet(
      internet: {
        q3: [
          rec('One', '198.51.100.1', 27960),
          rec('Two', '198.51.100.2', 27960),
          rec('Three', '198.51.100.3', 27960),
          rec('Four', '198.51.100.4', 27960),
        ],
      },
    )
      ..stream = true
      ..hold = hold
      ..sources = const [
        SourceSeen('master.ioquake3.org', 18, 'direct', 2),
        SourceSeen('master0.excessiveplus.net', 0, 'querying'),
      ];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.pump(ServersModel.streamFlushEvery + const Duration(milliseconds: 50));

    await t.pumpWidget(
      RehlswHost(
        colors: classic2003Original,
        child: SourcesWindow(model: m, onClose: () {}),
      ),
    );
    await t.pump();

    var s2003 = t.widget<Sources2003>(find.byType(Sources2003));
    expect(s2003.note, 'Scanning: 2 of 4 servers');
    expect(s2003.note, isNot('Not listed yet.'));
    expect(s2003.rows.any((r) => r.$1 == 'master.ioquake3.org' && r.$3 == '18' && r.$4 == '2' && r.$5 == 'Master'), isTrue);
    expect(s2003.rows.any((r) => r.$1 == 'master0.excessiveplus.net' && r.$3 == '...' && r.$5 == 'Querying...'), isTrue);
    expect(t.widget<OldText>(find.byKey(const ValueKey<String>('sources:note'))).text, 'Scanning: 2 of 4 servers');

    // Update live while open in 2003 skin
    net.emitSources(const [
      SourceSeen('master.ioquake3.org', 18, 'direct', 6),
      SourceSeen('master0.excessiveplus.net', 9, 'direct', 1),
    ]);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 220)));
    net.emitProgress(4, 4);
    await t.pump();

    s2003 = t.widget<Sources2003>(find.byType(Sources2003));
    expect(s2003.note, 'Scanning: 4 of 4 servers');
    expect(s2003.rows.any((r) => r.$1 == 'master.ioquake3.org' && r.$3 == '18' && r.$4 == '6' && r.$5 == 'Master'), isTrue);
    expect(s2003.rows.any((r) => r.$1 == 'master0.excessiveplus.net' && r.$3 == '9' && r.$4 == '1' && r.$5 == 'Master'), isTrue);

    hold.complete();
    await t.pump();
    await t.pump();
    s2003 = t.widget<Sources2003>(find.byType(Sources2003));
    expect(s2003.note, '4 asked, 4 answered, 0 fake, 4 in the list');
  });

  testWidgets('Sources maps backend provider to exact untranslated reHLSW Master and no answer during outage', (t) async {
    final net = FakeNet(
      internet: {
        'Counter-Strike 1.6': [rec('CS Pub', '198.51.100.1', 27015, game: 'Counter-Strike 1.6')],
      },
    )..sources = const [
        SourceSeen('Steam', 6400, 'backend', 120),
        SourceSeen('ms.gs4u.net', 0, 'direct'),
      ];
    final m = model(net: net);
    m.chooseGame('Counter-Strike 1.6');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final rows = m.sourceRows('Counter-Strike 1.6');
    final steam = rows.firstWhere((r) => r.name == 'Steam');
    expect(steam.by, 'reHLSW Master');
    expect(steam.listed, '6400');
    expect(steam.fakes, '120');
    final gs4u = rows.firstWhere((r) => r.name == 'ms.gs4u.net');
    expect(gs4u.by, 'Master');

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(width: 460, height: 390, child: SourcesWindow(model: m, onClose: () {})),
      ),
    );
    final steamRow = find.byKey(const ValueKey<String>('source:Steam'));
    final label = t.widget<Label>(find.descendant(of: steamRow, matching: find.byWidgetPredicate((w) => w is Label && w.text == 'reHLSW Master')));
    expect(label.raw, isTrue, reason: 'reHLSW Master must stay untranslated');
    m.dispose();
  });

  testWidgets('Sources window: 520 px wide, every address of Quake 3 whole; Enter on a tick switches it and the window stays', (t) async {
    await faces(t);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m, size: const Size(1280, 800));
    await t.tap(find.byKey(const ValueKey<String>('button:sources')));
    await t.pump();
    final win = find.byKey(const ValueKey<String>('sources-window'));
    expect(t.getSize(win).width, closeTo(520, 2));
    for (final s in m.sourcesOf(q3)) {
      final name = find.descendant(of: find.byKey(ValueKey<String>('source:$s')), matching: find.text(s));
      final text = t.renderObject<RenderParagraph>(find.descendant(of: name, matching: find.byType(RichText), matchRoot: true));
      expect(text.didExceedMaxLines, isFalse, reason: s);
    }
    final first = m.sourcesOf(q3).first;
    final tick = find.byKey(ValueKey<String>('source-on:$first'));
    Focus.of(t.element(find.descendant(of: tick, matching: find.byWidgetPredicate((w) => w is! Focus)).last)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(win, findsOneWidget, reason: 'Enter belongs to the focused tick');
    expect(m.sourcesOff(q3), {first.toLowerCase()});
  });

  testWidgets('Sources window: the titles stand over their columns also beside a scroll bar', (t) async {
    await faces(t);
    final net = q3Net()..sources = const [SourceSeen('master.ioquake3.org', 18, 'direct', 12)];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    for (final height in const <double>[560, 220]) {
      await t.pumpWidget(RehlswHost(key: UniqueKey(), child: SizedBox(width: 520, height: height, child: SourcesWindow(model: m, onClose: () {}))));
      await t.pump();
      await t.pump();
      final row = find.byKey(const ValueKey<String>('source:master.ioquake3.org'));
      expect(find.byType(LaneBar), height < 300 ? findsOneWidget : findsNothing);
      for (final (title, cell) in const <(String, String)>[('Listed', '18'), ('Fake', '12')]) {
        expect(t.getRect(find.text(title)).right, closeTo(t.getRect(find.descendant(of: row, matching: find.text(cell))).right, 1), reason: '$title at $height');
      }
    }
  });

  testWidgets('Sources2003 ignores right-click toggles and supports keyboard Enter on each row', (t) async {
    await faces(t);
    final toggled = <(String, bool)>[];
    await t.pumpWidget(
      RehlswHost(
        colors: classicSkinThemes['2003 Original'],
        child: Sources2003(
          game: 'Quake 3 Arena',
          rows: const <(String, bool, String, String, String)>[
            ('master.one', true, '10', '', 'Master'),
            ('master.two', false, '', '', 'Off'),
          ],
          onToggle: (name, on) => toggled.add((name, on)),
          note: '',
          onRefresh: () {},
          onClose: () {},
        ),
      ),
    );
    await t.pump();

    final row1 = find.byKey(const ValueKey<String>('source:master.one'));
    expect(row1, findsOneWidget);

    // Right-click must not toggle the source.
    await t.tap(row1, buttons: kSecondaryButton, warnIfMissed: false);
    await t.pump();
    expect(toggled, isEmpty);

    // Primary click toggles.
    await t.tap(row1, warnIfMissed: false);
    await t.pump();
    expect(toggled, [('master.one', false)]);

    // Keyboard focus + Enter toggles via KeyTap.
    final row2 = find.byKey(const ValueKey<String>('source:master.two'));
    Focus.of(t.element(find.descendant(of: row2, matching: find.byWidgetPredicate((w) => w is! Focus)).last)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(toggled, [('master.one', false), ('master.two', true)]);
  });
}
