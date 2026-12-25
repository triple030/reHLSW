/// Golden cases of every built area: one test per case, named by its id. An area is done when all its cases pass.
library;

import 'package:test/test.dart';

import 'golden/catalog_adapter.dart';
import 'golden/fake_filter_adapter.dart';
import 'golden/join_adapter.dart';
import 'golden/lan_adapter.dart';
import 'golden/library_adapter.dart';
import 'golden/masters_adapter.dart';
import 'golden/queries_adapter.dart';
import 'golden/rcon_adapter.dart';
import 'golden/runner.dart';
import 'golden/security_adapter.dart';
import 'golden/server_info_adapter.dart';
import 'golden/server_lists_adapter.dart';

final List<AreaAdapter> adapters = [CatalogAdapter(), QueriesAdapter(), MastersAdapter(), FakeFilterAdapter(), ServerListsAdapter(), ServerInfoAdapter(), JoinAdapter(), LibraryAdapter(), LanAdapter(), RconAdapter(), SecurityAdapter()];

void main() {
  for (final a in adapters) {
    group(a.area, () {
      for (final c in loadCases(a.area)) {
        test(c.id, skip: a.covers(c) ? (a.skipReason(c) ?? false) : 'not built yet', () async {
          final act = await a.run(c);
          final exp = a.expectedFor(c);
          final d = jsonDiff(exp, act);
          if (d != null) fail('${c.id}: $d');
        });
      }
    });
  }
}
