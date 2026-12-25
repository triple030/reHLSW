import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/queries_adapter.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'support.dart';

class _NullTrackerNet extends FakeNet {
  _NullTrackerNet(this._queries);
  final Queries _queries;

  @override
  Queries? get queries => _queries;

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
  }) => null;
}

void main() {
  test('ChallengeReusingServerNet.tracker uses resolved Doom carrier GameDef from inner.tracker', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final coreNet = CoreNet(env);
    final wrapped = ChallengeReusingServerNet(coreNet);

    final doom = catalog.byKey('doom')!;
    final tracker = wrapped.tracker(doom, '198.51.100.40', 10666, 10666);
    expect(tracker, isNotNull);
    expect(doomCarriers, contains(tracker!.d.key), reason: 'must track using resolved carrier, not meta doom entry');
  });

  test('ChallengeReusingServerNet.tracker returns null when inner.tracker returns null', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final wrapped = ChallengeReusingServerNet(_NullTrackerNet(Queries(env)));

    final q3 = catalog.byKey('quake3')!;
    expect(wrapped.tracker(q3, '198.51.100.41', 27960, 27960), isNull);
  });
}
