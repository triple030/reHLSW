// 05 L0c: a stream flush builds again only the visible
// rows whose own content changed; rows that only moved keep their built widget, a progress tick builds no row. Counted.
import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'skins_support.dart';
import 'support.dart';

class _StreamNet extends FakeNet {
  _StreamNet(this.rows) : super(internet: {'Quake 3 Arena': rows});
  final List<ServerRecord> rows;
  ListSink? listed;
  RowSink? found;
  ProbeProgress? progress;
  final Completer<void> done = Completer<void>();

  @override
  Future<InternetResult> scan(GameDef d,
      {void Function(String)? status,
      ProbeProgress? progress,
      Set<String> off = const {},
      bool dropFakes = true,
      ListSink? listed,
      RowSink? found,
      SourcesSink? sources,
      bool Function()? cancelled}) async {
    this.listed = listed;
    this.found = found;
    this.progress = progress;
    await done.future;
    return InternetResult(rows);
  }
}

List<ServerRecord> _made(int n) {
  final r = Random(5);
  return [
    for (var i = 0; i < n; i++)
      rec('Server ${i + 1}', '10.0.${i ~/ 250}.${1 + i % 250}', 27960, players: r.nextInt(17), ping: 10 + r.nextInt(250), map: 'q3dm${1 + i % 19}'),
  ];
}

void main() {
  for (final skin in allSkins) {
    testWidgets('$skin: a flush builds only the rows whose content changed', (t) async {
      final rows = _made(600);
      final net = _StreamNet(rows);
      final (m, _, _) = await pumpSkin(t, skin, size: const Size(1280, 860), net: net);
      await t.pump(const Duration(milliseconds: 50));
      final d = catalog.byName('Quake 3 Arena')!;
      net.listed!(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      // the first answers: the list sorted by latency fills from the top
      for (final f in rows.take(60)) {
        net.found!(f);
      }
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      final visible = ServerListController.last!.visibleRows;
      // a progress tick: nothing of the rows changed
      ServerListController.rowBuilds = 0;
      net.progress!(600, 60);
      await t.pump(const Duration(milliseconds: 300));
      expect(ServerListController.rowBuilds, 0, reason: '$skin: rows built by a progress tick');
      // answers of rows far down the sort (high latency): rows above them only move down, the visible ones do not change
      final slow = [for (final f in rows.skip(60)) f.copyWith(pingMs: 5000)].take(30).toList();
      ServerListController.rowBuilds = 0;
      for (final f in slow) {
        net.found!(f);
      }
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(ServerListController.rowBuilds, 0, reason: '$skin: no visible row changed ($visible visible)');
      // three fast answers go in at the top: three rows are new, the rest only move one place or more
      final fast = [for (final f in rows.skip(100).take(3)) f.copyWith(pingMs: 1)];
      ServerListController.rowBuilds = 0;
      for (final f in fast) {
        net.found!(f);
      }
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(ServerListController.rowBuilds, lessThanOrEqualTo(3), reason: '$skin: rows built when 3 rows came in at the top ($visible visible)');
      net.done.complete();
      await t.pump(const Duration(seconds: 1));
      m.dispose();
      await settle(t);
    });
  }
}
