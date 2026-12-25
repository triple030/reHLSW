// 04 F1a with 02 rule 11 (I2): the app judges the rows of a scan again after the scan and after its follow ups; a
// farm-size address the scan's sample kept is never hidden by those second judgements, the sampled farm stays hidden.

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'budget_test.dart' show BindingClock, run;
import 'support.dart';

const String hl = 'Half-Life (Steam)';
const String realHost = '9.9.8.1', farmHost = '9.9.8.2';

ServerRecord row(String host, int port, String name) =>
    ServerRecord(name: name, game: hl, players: 0, max: 20, map: 'de_dust2', pingMs: 30, host: host, port: port, proto: 48);

/// The scan as the Valve flow leaves it: the sample's verdicts in the network's notes, the rows, follow ups after it.
class SampledNet extends CoreNet {
  SampledNet(super.env);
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
    // a real hosting address of 70 servers whose names its own answers make look like copies (a judge without the
    // sample would call it a farm), and a sampled farm
    env.mirrors.farms
      ..set(realHost, '')
      ..set(farmHost, 'sample: names change at every query');
    final rows = <ServerRecord>[
      for (var i = 0; i < 70; i++) row(realHost, 27015 + i, 'Copy $i'),
      for (var i = 0; i < 70; i++) row(i < 35 ? '9.9.9.1' : '9.9.9.2', 27015 + i, 'Copy $i'),
      for (var i = 0; i < 70; i++) row(farmHost, 27015 + i, 'Farm $i'),
    ];
    return InternetResult(rows, later: Future<List<ServerRecord>>.delayed(const Duration(seconds: 2), () => rows));
  }
}

void main() {
  test('the judge without the sample would hide the real address (the case is real)', () {
    final items = [
      for (var i = 0; i < 70; i++) fakeItemOf(row(realHost, 27015 + i, 'Copy $i')),
      for (var i = 0; i < 70; i++) fakeItemOf(row(i < 35 ? '9.9.9.1' : '9.9.9.2', 27015 + i, 'Copy $i')),
    ];
    expect(judgeFakes(items, farms: FarmNotes()).take(70).whereType<String>(), isNotEmpty);
  });

  testWidgets('04 F1a, I2: after the scan and after its follow ups the sampled real address stays, the sampled farm stays hidden', (t) async {
    final clock = BindingClock(t);
    final env = QueryEnv(catalog: catalog, net: FakeNetwork(clock), clock: clock);
    final m = ServersModel(
      catalog: catalog,
      net: SampledNet(env),
      settings: plat.Settings()..setBool('srv.hideDead', false),
      fs: plat.MemFs(),
      userDir: '/user',
      now: () => t.binding.clock.now(),
    );
    m.chooseGame(hl);
    List<String?> whyOf(String host) => [for (final ListRow r in m.internetList!.rows) if (r.rec.host == host) r.fake];
    for (var i = 0; i < 20 && (m.internetList?.scanning ?? true); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(whyOf(realHost).whereType<String>(), isEmpty, reason: 'after the scan');
    expect(whyOf(farmHost).every((w) => w != null && w.startsWith('farm')), isTrue);
    await run(t, 4);
    expect(whyOf(realHost).whereType<String>(), isEmpty, reason: 'after the follow ups');
    expect(whyOf(farmHost).every((w) => w != null && w.startsWith('farm')), isTrue);
    expect([for (final r in m.view) r.rec.host], contains(realHost));
  });
}
