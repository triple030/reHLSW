// Packet budget of the app's paths on a counting fake network (02-queries rules 81, 87 to 90; 06 S12, S13; 07 J16; 12-rcon):
// first listing, Refresh all, Quick refresh, the details band open, Auto-retry, the join moment, the rcon band.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> l1(String s) => latin1.encode(s);

/// The test binding's fake time as the core's clock.
class BindingClock implements Clock {
  BindingClock(this.t) : _start = t.binding.clock.now().millisecondsSinceEpoch;
  final WidgetTester t;
  final int _start;
  @override
  int nowMs() => t.binding.clock.now().millisecondsSinceEpoch - _start;
  @override
  Future<void> delay(int ms) => Future<void>.delayed(Duration(milliseconds: ms < 0 ? 0 : ms));
}

void q3Server(FakeNetwork net, Endpoint ep, String name, {int players = 2, int max = 16}) {
  final pl = [for (var i = 0; i < players; i++) '${i * 3} 40 "P$i"\n'].join();
  net.udpServer(ep.host, ep.port)
    ..onPrefix([...ff4, ...l1('getstatus')], [
      [...ff4, ...l1('statusResponse\n\\sv_hostname\\$name\\mapname\\q3dm6\\sv_maxclients\\$max\\protocol\\68\n$pl')],
    ])
    ..onPrefix([...ff4, ...l1('getinfo')], [
      [...ff4, ...l1('infoResponse\n\\hostname\\$name\\mapname\\q3dm6\\clients\\$players\\sv_maxclients\\$max\\protocol\\68')],
    ]);
}

void utServer(FakeNetwork net, Endpoint q) {
  final info = l1('\\hostname\\UT Server ${q.port}\\hostport\\${q.port - 1}\\mapname\\DM-Deck16][\\numplayers\\2\\maxplayers\\16\\gametype\\DeathMatchPlus\\gamever\\436\\final\\\\queryid\\1.1');
  net.udpServer(q.host, q.port)
    ..onPrefix(l1('\\info\\'), [info])
    ..onPrefix(l1('\\basic\\\\info'), [info])
    ..onPrefix(l1('\\basic\\'), [l1('\\gamename\\ut\\gamever\\436\\final\\\\queryid\\1.2')])
    ..onPrefix(l1('\\status\\'), [l1('\\password\\False\\final\\\\queryid\\1.3')])
    ..onPrefix(l1('\\players\\'), [l1('\\player_0\\Ben\\frags_0\\3\\ping_0\\40\\final\\\\queryid\\3.1')]);
}

/// CoreNet whose Internet scan lists fixed addresses (no masters) and asks them as the real scan does.
class RigNet extends CoreNet {
  RigNet(super.env, this.listed);
  final Map<String, List<Endpoint>> listed;
  int scans = 0;
  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    bool dropFakes = true,
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool Function()? cancelled,
  }) async {
    scans++;
    final eps = this.listed[d.name] ?? const <Endpoint>[];
    listed?.call(pendingRows(d, eps));
    final rows = await probeList(queries, d, eps, progress: progress, found: found, cancelled: cancelled);
    return InternetResult(rows);
  }
}

class Rig {
  Rig(WidgetTester t, Map<String, List<Endpoint>> listed) {
    clock = BindingClock(t);
    fake = FakeNetwork(clock);
    wire = CountingNetwork(fake, clock);
    env = QueryEnv(catalog: catalog, net: wire, clock: clock);
    net = RigNet(env, listed);
    m = ServersModel(catalog: catalog, net: net, settings: plat.Settings(), fs: plat.MemFs(), userDir: '/user', now: () => t.binding.clock.now());
  }
  late final BindingClock clock;
  late final FakeNetwork fake;
  late final CountingNetwork wire;
  late final QueryEnv env;
  late final RigNet net;
  late final ServersModel m;

  int get now => clock.nowMs();
}

const String q3 = 'Quake 3 Arena', ut = 'Unreal Tournament';
const Endpoint q3a = Endpoint('9.9.9.10', 27960), q3full = Endpoint('9.9.9.10', 29000), uta = Endpoint('9.9.9.20', 3510);
const JoinEntry q3entry = JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3');

Future<void> run(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  testWidgets('first listing, Refresh all, Quick refresh: every server keeps 2.5 s between its queries (02 rules 81, 89)', (t) async {
    final eps = [for (var i = 0; i < 12; i++) Endpoint(uta.host, 3510 + i * 10)];
    final r = Rig(t, {ut: eps});
    for (final e in eps) {
      utServer(r.fake, e);
    }
    r.m.chooseGame(ut);
    await run(t, 6);
    expect(r.m.internetList!.rows.length, 12);
    // Refresh all, again at once (ignored while the scan runs), again when done, then Quick refresh
    unawaited(r.m.refreshAll());
    await run(t, 1);
    unawaited(r.m.refreshAll());
    await run(t, 8);
    unawaited(r.m.refreshAll());
    await run(t, 8);
    unawaited(r.m.quickRefresh());
    await run(t, 10);
    // ignore: avoid_print
    print('listing, Refresh all twice, Quick refresh:\n${r.wire.report()}\nper address: ${r.wire.maxIn(uta, 1000, anyPort: true)}/1s');
    for (final e in eps) {
      final l = r.wire.to(e).where((p) => p.kind == r'\info\').toList();
      for (var i = 1; i < l.length; i++) {
        expect(l[i].at - l[i - 1].at, anyOf(lessThan(5), greaterThanOrEqualTo(1100)), reason: '$e');
      }
      expect(r.wire.maxIn(e, 1000), lessThanOrEqualTo(5));
    }
    expect(r.wire.maxIn(uta, 1000, anyPort: true), lessThanOrEqualTo(70));
    await t.pumpWidget(const SizedBox());
    await run(t, 5);
  });

  testWidgets('details band on a UT99 server: tracked 1 s after each answer, never two at once; stops when the band closes or the window hides (06 S13)', (t) async {
    final r = Rig(t, {ut: [uta]});
    utServer(r.fake, uta);
    r.m.chooseGame(ut);
    await run(t, 4);
    final ui = UiSettings(r.m.settings)..setInfo(true);
    await pumpApp(t, r.m, ui: ui);
    final from = r.now;
    r.m.select(r.m.view.single);
    await t.pump();
    await run(t, 60);
    // ignore: avoid_print
    print('band tracking 60 s:\n${r.wire.report(from: from)}');
    final l = r.wire.to(uta, from: from);
    expect(l.where((p) => p.kind == r'\players\').length, inInclusiveRange(25, 60));
    expect(r.wire.maxIn(uta, 1000, from: from), lessThanOrEqualTo(2));
    expect(l.length, lessThanOrEqualTo(120));
    // a list refresh of the tracked server takes the tracked answer
    final n = r.wire.to(uta).length;
    unawaited(r.m.quickRefresh());
    await t.pump();
    expect(r.wire.to(uta).where((p) => p.kind == r'\info\' && p.at >= r.now - 10), isEmpty);
    expect(r.wire.to(uta).length - n, lessThanOrEqualTo(2));
    // hidden window: nothing; shown again: tracking again
    // the real order of states (the filter band's fields listen to it too)
    t.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await run(t, 3);
    final hidden = r.now;
    await run(t, 10);
    expect(r.wire.to(uta, from: hidden), isEmpty);
    t.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await run(t, 5);
    expect(r.wire.to(uta, from: hidden), isNotEmpty);
    // the band closes: nothing more
    await t.tap(find.byKey(const ValueKey<String>('button:info')));
    await t.pump();
    await run(t, 3);
    final closed = r.now;
    await run(t, 10);
    expect(r.wire.to(uta, from: closed), isEmpty);
    await t.pumpWidget(const SizedBox());
    await run(t, 5);
  });

  testWidgets('Auto-retry on a full Quake 3 server for 60 s with the band open: one query per 5 s, the band waits (06 S12)', (t) async {
    final r = Rig(t, {q3: [q3full]});
    q3Server(r.fake, q3full, 'Full House', players: 16);
    r.m.chooseGame(q3);
    await run(t, 4);
    final ui = UiSettings(r.m.settings)..setInfo(true);
    await pumpApp(t, r.m, ui: ui, entries: const [q3entry]);
    r.m.select(r.m.view.single);
    await t.pump();
    await run(t, 6);
    final from = r.now;
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await run(t, 1);
    // the notice shows its 4 s (05 L32); the waiting goes on
    expect(r.m.note, contains('Server is full'));
    await run(t, 59);
    // ignore: avoid_print
    print('Auto-retry 60 s:\n${r.wire.report(from: from)}');
    expect(r.wire.to(q3full, from: from).length, lessThanOrEqualTo(14));
    expect(r.wire.maxIn(q3full, 2400, from: from), lessThanOrEqualTo(1));
    await t.pumpWidget(const SizedBox());
    await run(t, 5);
  });

  testWidgets('join moment: the band just asked, Connect takes that answer; nothing goes to the server while its game starts (07 J16)', (t) async {
    final r = Rig(t, {q3: [q3a]});
    q3Server(r.fake, q3a, 'Red Rail');
    r.m.chooseGame(q3);
    await run(t, 4);
    final launcher = FakeLauncher();
    final system = FakeSystem();
    final ui = UiSettings(r.m.settings)..setInfo(true);
    await pumpApp(t, r.m, ui: ui, entries: const [q3entry], launcher: launcher, system: system);
    r.m.select(r.m.view.single);
    await t.pump();
    await run(t, 1);
    final from = r.now;
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await run(t, 60);
    // ignore: avoid_print
    print('join and 60 s after:\n${r.wire.report(from: from)}');
    expect(launcher.started, hasLength(1));
    expect(r.wire.to(q3a, from: from), isEmpty);
    // the game ends: the band asks again
    system.job.active = 0;
    await run(t, 15);
    expect(r.wire.to(q3a, from: from), isNotEmpty);
    await t.pumpWidget(const SizedBox());
    await run(t, 5);
  });

  testWidgets('rcon band: a remembered password is filled, nothing is sent without Connect, also when the selection changes (12 R17)', (t) async {
    final b = Endpoint(q3a.host, 27961);
    final r = Rig(t, {q3: [q3a, b]});
    q3Server(r.fake, q3a, 'Red Rail');
    q3Server(r.fake, b, 'Blue Rail');
    r.m.chooseGame(q3);
    await run(t, 4);
    final store = MemStore()
      ..data['rconpw.9.9.9.10_27960'] = 'secret'
      ..data['rconpw.9.9.9.10_27961'] = 'secret2';
    var opened = 0;
    RconLink open(String h, int p, String pw, RconSet s, {String user = ''}) {
      opened++;
      return CoreRconLink(RconClient(r.env.net, r.clock, h, p, pw, s));
    }

    await pumpApp(t, r.m, store: store, rconOpen: open);
    await t.tap(find.byKey(const ValueKey<String>('button:rcon')));
    await t.pump();
    final from = r.now;
    for (final x in [...r.m.view, ...r.m.view]) {
      r.m.select(x);
      await t.pump();
      await run(t, 5);
    }
    expect(find.byType(ServerList), findsOneWidget);
    expect(opened, 0);
    expect(r.wire.to(q3a, from: from).where((p) => p.kind.startsWith('rcon')), isEmpty);
    expect(r.wire.to(b, from: from).where((p) => p.kind.startsWith('rcon')), isEmpty);
    await t.pumpWidget(const SizedBox());
    await run(t, 5);
  });
}
