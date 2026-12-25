// 13 S65: the sidebar Recent names and the ignored addresses are foreign data, never asked of the language table.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  tearDown(() {
    Lang.debugAsked = null;
    dialogWindows = true;
  });

  testWidgets('13 S65 sidebar Recent: the server name and the address of an unnamed server are raw', (t) async {
    final m = model(net: q3Net(), now: () => DateTime(2026, 12, 2, 3));
    m.history.record(q3, '198.51.100.10', 27960, 0, 'Frag Arena');
    m.history.record(q3, '198.51.100.11', 27961, 0, '');
    final asked = Lang.debugAsked = <String>[];
    await pumpApp(t, m);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('recent:1')), findsOneWidget);
    expect(asked, isNot(contains('Frag Arena')));
    expect(asked, isNot(contains('198.51.100.11:27961')));
    expect(asked, contains('Recent'), reason: 'our own texts are still asked');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('13 S65 Ignored servers: the addresses are raw', (t) async {
    dialogWindows = false;
    final m = model();
    m.ignored.add(['198.51.100.9:27015']);
    await pumpApp(t, m);
    await t.pump();
    final asked = Lang.debugAsked = <String>[];
    unawaited(showIgnoredServers(t.element(find.byType(Label).first), m));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey<String>('ignored:198.51.100.9:27015')), findsOneWidget);
    expect(asked, isNot(contains('198.51.100.9:27015')));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
