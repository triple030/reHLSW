// Journeys: defects seen in the offscreen shots of the real build, pinned down
// as widget tests with the real fonts.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_servers_test.dart' show Run, key;
import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'qa_fonts.dart';
import 'skins_support.dart';
import 'support.dart';

/// Texts under [within] that are wider than the room they show in and do not end with an ellipsis: cut mid letter.
List<String> cutMidLetter(WidgetTester t, Finder within) {
  final out = <String>[];
  for (final e in find.descendant(of: within, matching: find.byType(RichText)).evaluate()) {
    final rp = e.renderObject;
    if (rp is! RenderParagraph || !rp.hasSize || !rp.attached) {
      continue;
    }
    final text = rp.text.toPlainText();
    if (text.trim().isEmpty || (rp.softWrap && rp.maxLines != 1)) {
      // a text that wraps is not cut
      continue;
    }
    var shown = rp.localToGlobal(Offset.zero) & rp.size;
    RenderObject? p = rp.parent;
    while (p != null) {
      if (p is RenderClipRect) {
        shown = shown.intersect(p.localToGlobal(Offset.zero) & p.size);
      }
      p = p.parent;
    }
    final need = rp.getMaxIntrinsicWidth(double.infinity);
    if (need > shown.width + 1 && rp.overflow != TextOverflow.ellipsis) {
      // where: the nearest keyed part above it
      var where = '';
      e.visitAncestorElements((a) {
        final k = a.widget.key;
        if (k is ValueKey<String>) {
          where = k.value;
          return false;
        }
        return true;
      });
      out.add('"$text" needs ${need.round()} px, shows ${shown.width.round()} (in $where)');
    }
  }
  return out;
}

void main() {
  setUpAll(loadRealFonts);

  for (final look in everySkin) {
    testWidgets('05 L22d ($look), J-12: on History the Last connected column stands at the place of the Version column, after Latency', (t) async {
      final r = Run(look);
      r.m.history.record(q3, '198.51.100.4', 27960, 0, 'Server 3');
      await r.open(t);
      List<String> titles() {
        final cells = <(double, String)>[
          for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('header:')).evaluate())
            (t.getTopLeft(find.byWidget(e.widget).first).dx, (e.widget.key! as ValueKey<String>).value.substring(7)),
        ]..sort((a, b) => a.$1.compareTo(b.$1));
        return <String>[for (final c in cells) c.$2];
      }

      final internet = titles();
      expect(internet.indexOf('Country'), internet.indexOf('Latency') + 1, reason: 'Internet: $internet');
      expect(internet.indexOf('Version'), internet.indexOf('Country') + 1, reason: 'Internet: $internet');
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      final history = titles();
      expect(history.indexOf('Version'), internet.indexOf('Version'), reason: 'History, left to right (Version is Last connected here): $history');
      await closeApp(t);
    });
  }

  // the looks with the Preview band (2003, 2005 and 2007 have the Server info window, which counts nobody connecting)
  for (final look in const <String>['reHLSW', ...retroThemes]) {
    testWidgets('06 S8a ($look), J-10: the Players panel of a server that did not answer claims no connecting players', (t) async {
      final dead = rec('Red Rail Arena', '198.51.100.9', 27960, players: 14, bots: 2, ping: 44);
      final ok = rec('Frag Fest', '198.51.100.1', 27960, players: 3, ping: 18);
      // the list has both; only one answers the details query
      final net = FakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[ok, dead]}, answers: <String, ServerRecord>{'198.51.100.1:27960': ok});
      final r = Run(look, net: net);
      r.m.settings.set('srv.info', '1');
      await r.open(t);
      await r.choose(t, r.row('Red Rail Arena'));
      await turn(t);
      await t.pump(const Duration(seconds: 2));
      expect(key('details-band'), findsOneWidget);
      expect(find.text('The server did not answer.'), findsWidgets);
      final claims = <String>[
        for (final s in shownTexts(t))
          if (s.contains('connecting')) s,
      ];
      expect(claims, isEmpty, reason: 'nobody was asked, yet the panel counts players that "are connecting"');
      await closeApp(t);
    });
  }

  for (final look in const <String>['Retro Dark', 'Windows XP Silver']) {
    testWidgets('J-13 02 rule 37 ($look): the IP/Port box shows the name of the chosen server without its colour codes', (t) async {
      final red = rec('^1Red^7 Rail Arena', '198.51.100.9', 27960, players: 3, ping: 44);
      final net = FakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[red]}, answers: <String, ServerRecord>{'198.51.100.9:27960': red});
      final r = Run(look, net: net);
      await r.open(t);
      await r.choose(t, r.at('198.51.100.9'));
      await turn(t);
      final box = t.widget<EditableText>(find.descendant(of: key('win-address'), matching: find.byType(EditableText)));
      expect(box.controller.text, contains('198.51.100.9:27960'));
      // the same raw name goes into the window title of the Windows themes (retro_servers.dart, title)
      expect(box.controller.text, isNot(contains('^')), reason: 'drawing strips the codes (the list shows "Red Rail Arena")');
      await closeApp(t);
    }, skip: skipFinding);
  }

  testWidgets('05 L34 (reHLSW), J-11, design window-01-servers: a long game name and the time of a Recent row end with an ellipsis in the sidebar, never mid letter', (t) async {
    final r = Run('reHLSW');
    final et = catalog.byKey('wolfenstein_et')!.name;
    r.m.settings
      ..set('games.pinned', 'quake3')
      ..set('games.recent', 'wolfenstein_et')
      ..set('ui.density', 'design');
    r.m.history.record('Unreal Tournament', '198.51.100.30', 7777, 0, 'UT99 Facing Worlds');
    r.clock = r.clock.add(const Duration(days: 2));
    await r.open(t);
    expect(UiSettings(r.m.settings).sidebar, isTrue);
    expect(key('game:$et'), findsOneWidget);
    expect(key('recent:0'), findsOneWidget);
    expect(cutMidLetter(t, key('servers-sidebar')), isEmpty);
    await closeApp(t);
  });

  // The same hard cut looked for in every part of the reHLSW Servers window (J-11 sweep): long names in the lists,
  // the bands open, the three tabs with rows.
  testWidgets('05 L34 (reHLSW): no text of the Servers window is cut mid letter, with long names on Internet, Lists and History', (t) async {
    const long = 'The Longest Server Name Of The Whole Internet With Clan Tags And Rules And A Web Address';
    final rows = <ServerRecord>[
      rec(long, '198.51.100.1', 27960, players: 14, bots: 2, ping: 44, map: 'a_very_long_map_name_of_a_custom_map_pack_v2', mode: 'Capture the Flag Instagib Deluxe', version: '1.32c linux-i386 Oct 28 2019'),
      rec('Short', '198.51.100.2', 27960, players: 3, ping: 18),
    ];
    final net = FakeNet(internet: <String, List<ServerRecord>>{q3: rows}, answers: <String, ServerRecord>{for (final x in rows) '${x.host}:${x.port}': x});
    final r = Run('reHLSW', net: net);
    final et = catalog.byKey('wolfenstein_et')!.name;
    r.m.settings
      ..set('games.pinned', 'quake3,wolfenstein_et')
      ..set('games.recent', 'wolfenstein_et')
      ..set('srv.info', '1')
      ..set('srv.rcon', '1')
      ..set('srv.filters', '1')
      ..set('ui.density', 'design');
    r.m.history.record(q3, '198.51.100.1', 27960, 0, long);
    r.m.history.record(et, '198.51.100.30', 27960, 0, long);
    r.clock = r.clock.add(const Duration(days: 2));
    r.m.newList('A named list with a name longer than the sidebar is wide');
    final list = r.m.lists.names.firstWhere((n) => n.startsWith('A named'));
    expect(list.length, greaterThanOrEqualTo(30));
    await r.open(t);
    r.m.addToList(list, r.m.view.toList());
    // not counted: the head line of the Rcon band cuts the server's name and address by rule (12 R17d, a ClipRow)
    List<String> cut() => <String>[
      for (final x in cutMidLetter(t, find.byType(ServersWindow)))
        if (!x.endsWith('(in rcon:name)') && !x.endsWith('(in rcon-band)')) x,
    ];
    await r.choose(t, r.row(long));
    await turn(t);
    expect(key('details-band'), findsOneWidget);
    expect(r.ui.rcon && r.ui.filters, isTrue, reason: 'the three bands are open');
    expect(cut(), isEmpty, reason: 'Internet');
    await chooseTab(t, 'reHLSW', ServersTab.lists);
    await turn(t);
    r.m.useList(list);
    await turn(t);
    expect(key('list:$list'), findsOneWidget);
    expect(cut(), isEmpty, reason: 'Lists');
    await chooseTab(t, 'reHLSW', ServersTab.history);
    await turn(t);
    expect(cut(), isEmpty, reason: 'History');
    // the narrowest sidebar and window
    r.ui.setSidebarWidth(100);
    await t.pump();
    expect(cut(), isEmpty, reason: 'History, narrow sidebar');
    await chooseTab(t, 'reHLSW', ServersTab.internet);
    await turn(t);
    expect(cut(), isEmpty, reason: 'Internet, narrow sidebar');
    await closeApp(t);
  });
}
