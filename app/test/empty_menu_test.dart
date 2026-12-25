// 05 L19b (old app ServersWindow.EmptyMenu): a right click on the empty part of the list; History: Export history...
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'history_remove_test.dart' show joined;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  test('history export: every joined server in the list formats (L22, L20)', () {
    final m = joined(plat.MemFs());
    final (txt, skipped) = m.exportHistoryText('.txt');
    expect(txt.trim().split(RegExp(r'\r?\n')), ['198.51.100.12:27960', '198.51.100.11:27960', '198.51.100.10:27960']);
    expect(skipped, 0);
    expect(m.exportHistoryText('.csv').$1, contains('198.51.100.12:27960;$q3;Clan War'));
  });

  testWidgets('History: right click below the rows offers Export history...', (t) async {
    final m = joined(plat.MemFs());
    m.setTab(ServersTab.history);
    await pumpApp(t, m);
    await t.pump();
    final list = t.getRect(find.byType(ServerList).first);
    await t.tapAt(Offset(list.center.dx, list.bottom - 30), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Export history...'), findsOneWidget);
  });

  testWidgets('Lists: right click on the empty list: Add a server..., Add servers from clipboard, Undo remove', (t) async {
    final m = model(net: q3Net());
    m.setTab(ServersTab.lists);
    await pumpApp(t, m);
    await t.pump();
    final list = t.getRect(find.byType(ServerList).first);
    await t.tapAt(Offset(list.center.dx, list.top + 40), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Add a server...'), findsOneWidget);
    expect(find.text('Add servers from clipboard'), findsOneWidget);
    expect(find.text('Undo remove'), findsOneWidget);
    expect(q3, isNotEmpty);
  });
}
