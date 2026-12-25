/// Adapter of area 14-updates.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:rehlsw_platform/rehlsw_platform.dart';

import 'runner.dart';

const String exePath = 'C:/Games/reHLSW/reHLSW.exe';
const String dataPath = 'C:/Games/reHLSW/data/user';
final pc.ECPrivateKey testKey = newP256Key();
final String testPub = p256PublicKeyBase64(testKey);

Object? errOf(Object e) => {'error': 'InvalidDataException', 'message': '$e'};

/// A list signed by the test key of this run (the cases hold only the public half of the recording key).
String signedList({String version = '0.3.0', String? published = '2026-11-20', String? until, Object? notes, Map<String, Object?>? files}) {
  String? effUntil = until;
  if (effUntil == null && published != null && RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(published)) {
    final dt = DateTime.tryParse('${published}T00:00:00Z');
    if (dt != null) {
      final u = dt.add(const Duration(days: 180));
      String two(int n) => n.toString().padLeft(2, '0');
      effUntil = '${u.year}-${two(u.month)}-${two(u.day)}T00:00:00Z';
    }
  }
  return signedEnvelope(
      utf8.encode(jsonEncode({
        'schema': 1, 'version': version, if (published != null) 'published': published,
        if (effUntil != null) 'until': effUntil,
        'files': files ??
            {
              'win-x64': {'url': 'https://github.com/example/rehlsw/releases/download/v0.3.0/reHLSW.exe', 'size': 1000, 'sha256': 'a' * 64},
            },
        if (notes != null) 'notes': notes,
      })),
      testKey);
}

class _RecTransport implements HttpTransport {
  _RecTransport(this.name, this.handler);
  final String name;
  final HttpAns Function(HttpReq) handler;
  final List<(String, Duration)> calls = [];
  @override
  Future<HttpAns> send(HttpReq req, {required Duration timeout}) async {
    calls.add((req.url.toString(), timeout));
    return handler(req);
  }

  @override
  void close() {}
}

class UpdatesAdapter extends AreaAdapter {
  @override
  String get area => '14-updates';

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    switch (c.id) {
      case 'read-no-published' || 'read-bad-published':
        // U5: a list without a valid published date is refused
        return {'error': 'InvalidDataException', 'message': UpdateList.noDate};
      case 'check-answers':
        // U14: 20 s for the list look on every host (no backend pinned client)
        final client = (e! as Map)['client'] as Map;
        client['backend host'] = 'normal certificate check, 20 s';
        client['other host'] = 'normal certificate check, 20 s';
      case 'download-checks':
        // Single-EXE .new path removed; downloads delete mismatched targets immediately and mask mode to owner bits (0700).
        final rows = (e! as Map)['rows'] as List;
        (rows[0] as Map)['file'] = 'deleted';
        (rows[4] as Map)['result'] = '<program>.setup.exe ready';
        (rows[4] as Map)['linuxMode'] = 'owner bits only (masked with 0700)';
      case 'swap-steps':
        // Single-EXE swap() removed (Flutter desktop is always a folder program); retry and canReplace stay covered.
        final m = e! as Map;
        m['rows'] = [
          {'retry': 'each move up to 20 times, 500 ms apart, on in-use or access errors; any other error stops the step'},
        ];
    }
    return e;
  }

  Updater _updater({required UpdateSource source, HttpTransport? plain, Fs? fs, Clock? clock}) {
    final f = FakeTransport((_) => jsonAns(404, {'error': 'no_update'}));
    return Updater(
        source: source, plain: plain ?? f, fs: fs ?? MemFs(), clock: clock ?? FakeClock(),
        program: exePath, pid: 4242, userAgent: 'reHLSW/0.2.33 (windows; 10.0.19045.1; x64)', publicKey: testPub);
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final exp = c.expected;
    if (c.id.startsWith('read-')) return _read(c);
    if (c.id.startsWith('notes-')) return _notes(c);
    if (c.id.startsWith('guard-')) return _guard(c);
    switch (c.id) {
      case 'host-allowed':
        final s = UpdateSource(updateUrl: c.inputMap['updateUrl']! as String);
        return {for (final k in (exp! as Map).keys.cast<String>()) k: s.hostAllowed(k)};
      case 'source-update-url' || 'source-update-url-http':
        final s = UpdateSource(
            updateUrl: c.inputMap['updateUrl']! as String, releaseUrl: c.inputMap['releaseUrl'] as String? ?? '');
        return {
          'source': s.list,
          for (final k in (exp! as Map).keys.cast<String>())
            if (k.startsWith('hostAllowed:')) k: s.hostAllowed(k.substring(12)),
        };
      case 'release-key':
        return {'publicKey': releasePublicKey, 'made': releaseKeyMade, 'privateHalf': _noPrivateKeyInRepo() ? releaseKeyPrivateHalf : 'FOUND IN REPO'};
      case 'published-required':
        return {
          'rows': [
            for (final r in ((exp! as Map)['rows'] as List).cast<Map<String, Object?>>())
              () {
                var res = 'read';
                try {
                  UpdateList.read(signedList(published: r['published'] as String?),
                      current: '0.2.33', rid: 'win-x64', publicKey: testPub, lastPublished: r['seen']! as String,
                      source: UpdateSource(updateUrl: ''));
                } on DataError {
                  res = 'refused';
                }
                return {'published': r['published'], 'seen': r['seen'], 'result': res};
              }(),
          ],
        };
      case 'check-answers':
        return _checkAnswers();
      case 'download-checks':
        return _download();
      case 'redirects':
        return _redirects(c);
      case 'swap-steps':
        return _swap(c);
      case 'flow':
        return _flow();
      case 'release-tool':
        return _release(c);
      case 'source-release-list':
        return _releaseList(c);
    }
    throw StateError('no adapter for ${c.id}');
  }

  bool _noPrivateKeyInRepo() {
    final root = repoRoot();
    for (final d in ['packages', 'data', 'docs', 'tools', 'tests', 'app']) {
      final dir = Directory('${root.path}/$d');
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync(recursive: true, followLinks: false).whereType<File>()) {
        final p = f.path.replaceAll(r'\', '/');
        if (p.contains('/.dart_tool/') || p.contains('/build/') || f.lengthSync() > 2 << 20) continue;
        try {
          if (f.readAsStringSync().contains('BEGIN ${'EC '}PRIVATE KEY') || f.readAsStringSync().contains('BEGIN PRIVATE${' KEY'}')) return false;
        } on FileSystemException {
          continue;
        } on FormatException {
          continue;
        }
      }
    }
    return true;
  }

  Object? _read(GoldenCase c) {
    final i = c.inputMap;
    final text = c.id == 'read-too-big' ? 'x' * (i['listLength']! as int) : i['list']! as String;
    var published = '';
    try {
      final info = UpdateList.read(text,
          current: i['current'] as String? ?? '0.2.33', rid: i['rid'] as String? ?? 'win-x64', publicKey: i['publicKey']! as String,
          lastPublished: i['lastPublished'] as String? ?? '', source: UpdateSource(updateUrl: ''),
          published: (p) => published = p);
      return {'result': info?.toJson(), 'published': published};
    } on DataError catch (e) {
      return errOf(e);
    }
  }

  Object? _notes(GoldenCase c) {
    final i = c.inputMap;
    final text = i['list'] as String? ?? signedList(notes: i['notes']);
    final key = i['publicKey'] as String? ?? testPub;
    try {
      return {'result': [for (final n in UpdateList.notes(text, from: i['from']! as String, to: i['to']! as String, publicKey: key)) n.toJson()]};
    } on DataError catch (e) {
      return errOf(e);
    }
  }

  Future<Object?> _guard(GoldenCase c) async {
    final i = c.inputMap;
    final fs = MemFs();
    final files = (i['files'] as Map?)?.cast<String, Object?>() ?? {'exe': 'new', 'exe.old': 'old'};
    String sub(String s) => s.replaceAll('<EXE>', exePath);
    final names = {
      'exe': exePath, 'exe.old': '$exePath.old', 'exe.bad': '$exePath.bad', 'state': '$dataPath/update-state.txt',
      'list': '$dataPath/update-list.json', 'bad': '$dataPath/update-bad.txt',
    };
    for (final e in files.entries) {
      if (e.value != null) fs.write(names[e.key]!, utf8.encode(sub(e.value! as String)));
    }
    if (i['badFile'] != null) fs.write(names['bad']!, utf8.encode(i['badFile']! as String));
    final clock = FakeClock();
    final g = UpdateGuard(fs: fs, dataDir: dataPath, exe: exePath, clock: clock, windows: true);
    Map<String, Object?> snap() => {
          for (final e in names.entries)
            e.key: !fs.exists(e.value)
                ? null
                : e.key == 'list'
                    ? 'present'
                    : utf8.decode(fs.read(e.value)!).replaceAll(exePath, '<EXE>'),
        };
    String kind(GuardKind k) => switch (k) {
          GuardKind.normal => 'Normal', GuardKind.trying => 'Trying', GuardKind.notes => 'Notes', GuardKind.rolledBack => 'RolledBack', //
          GuardKind.back => 'Back',
        };
    final steps = <Object?>[];
    for (final st in ((c.expected! as Map)['steps'] as List).cast<Map<String, Object?>>()) {
      final call = st['call']! as String;
      final m = RegExp(r'^(\w+)(?:\(([^)]*)\))?').firstMatch(call)!;
      final args = (m[2] ?? '').split(',').map((x) => x.trim()).toList();
      Object? ret;
      switch (m[1]) {
        case 'Begin':
          g.begin(args[0], args[1], signedList());
          ret = null;
        case 'AtStart':
          if (call.contains('old file gone')) fs.delete('$exePath.old');
          final gg = call.contains('another path') ? UpdateGuard(fs: fs, dataDir: dataPath, exe: 'C:/Other/reHLSW.exe', clock: clock, windows: true) : g;
          final o = await gg.atStart(args[0]);
          final want = st['returns'] as Map?;
          ret = {'kind': kind(o.kind), if (want == null || want.containsKey('from')) 'from': o.from, if (want == null || want.containsKey('to')) 'to': o.to};
        case 'Holds':
          ret = g.holds;
        case 'Confirm':
          ret = g.confirm(args[0]);
        case 'Crashed':
          ret = await g.crashed(args[0]);
        case 'Interrupted':
          g.interrupted(args[0]);
          ret = null;
        case 'TakeNotes':
          final t = g.takeNotes(args[0]);
          ret = {'from': t.from, 'list': t.list == null ? null : 'present'};
        case 'IsBad':
          ret = g.isBad(args[0]);
        case 'ShouldOffer':
          ret = g.shouldOffer(args[0], manual: args[1] == 'manual true');
      }
      steps.add({'call': call, 'returns': ret, 'files': snap()});
    }
    return {'steps': steps};
  }

  Future<Object?> _checkAnswers() async {
    final rows = <Object?>[];
    Future<String> look(HttpAns a) async {
      final t = FakeTransport((_) => a);
      final u = _updater(source: UpdateSource(updateUrl: 'https://198.51.100.7:8445/update.json'), plain: t);
      var looked = '';
      try {
        final info = await u.check(current: '0.2.33', rid: 'win-x64', lastPublished: '', onPublished: (_) {}, onLooked: (w) => looked = w);
        if (info == null) return 'no update';
        return looked == FakeClock().now().toIso8601String() ? 'offer; update.lastCheck = now' : 'offer';
      } on DataError catch (e) {
        return 'error: $e';
      } on LookError {
        return 'error';
      }
    }

    rows.add({'status': 404, 'result': await look(jsonAns(404, {'error': 'no_update'}))});
    rows.add({'status': 500, 'result': await look(jsonAns(500, {'error': 'x'}))});
    rows.add({'status': 200, 'contentLength': 70000, 'result': await look(HttpAns(200, {'content-length': '70000'}, Stream.value(Uint8List(10))))});
    rows.add({'status': 200, 'bodyBytes': 65537, 'result': await look(HttpAns.bytes(200, {}, Uint8List(65537)))});
    rows.add({'status': 200, 'body': 'valid newer list', 'result': await look(HttpAns.bytes(200, {}, utf8.encode(signedList())))});
    // which client and timeout per host
    final p = _RecTransport('plain', (_) => jsonAns(404, {}));
    await _updater(source: UpdateSource(updateUrl: 'https://198.51.100.7:8445/update.json'), plain: p)
        .check(current: '0.2.33', rid: 'win-x64', lastPublished: '', onPublished: (_) {}, onLooked: (_) {});
    final p2 = _RecTransport('plain', (_) => jsonAns(404, {}));
    await _updater(source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json'), plain: p2)
        .check(current: '0.2.33', rid: 'win-x64', lastPublished: '', onPublished: (_) {}, onLooked: (_) {});
    return {
      'rows': rows,
      'client': {
        'backend host': '${p.calls.isNotEmpty ? 'normal certificate check' : 'other'}, ${p.calls.single.$2.inSeconds} s',
        'other host': '${p2.calls.isNotEmpty ? 'normal certificate check' : 'other'}, ${p2.calls.single.$2.inSeconds} s',
      },
    };
  }

  Future<Object?> _download() async {
    final good = Uint8List.fromList(List<int>.generate(1000, (i) => i * 7 & 255));
    final info = UpdateInfo('0.3.0', 'https://github.com/o/r/reHLSW.exe', 1000, sha256Hex(good));
    final rows = <Object?>[];
    Future<Map<String, Object?>> one(HttpAns a, Map<String, Object?> row) async {
      final fs = MemFs()..write(exePath, utf8.encode('old program'));
      fs.setMode(exePath, 0x1ED);
      final u = _updater(source: UpdateSource(updateUrl: ''), plain: FakeTransport((_) => a), fs: fs);
      try {
        final p = await u.download(info);
        return {
          ...row,
          'result': '<program>.setup.exe ready',
          'linuxMode': fs.mode(p) == ((fs.mode(exePath) ?? 0) & 0x1C0) ? 'owner bits only (masked with 0700)' : 'other',
        };
      } on DataError catch (e) {
        final out = {...row, 'result': 'error: $e'};
        if (row.containsKey('sha') || row.containsKey('contentLength')) {
          out['file'] = fs.exists(u.setupFile) ? 'left' : 'deleted';
        }
        return out;
      }
    }

    rows.add(await one(HttpAns(200, {'content-length': '999'}, Stream.value(good.sublist(0, 999))), {'contentLength': 999}));
    rows.add(await one(HttpAns(200, {}, Stream.fromIterable([good, Uint8List(1)])), {'bytes': 1001}));
    rows.add(await one(HttpAns(200, {}, Stream.value(good.sublist(0, 999))), {'bytes': 999}));
    rows.add(await one(HttpAns(200, {}, Stream.value(Uint8List(1000))), {'bytes': 1000, 'sha': 'other'}));
    rows.add(await one(HttpAns(200, {'content-length': '1000'}, Stream.value(good)), {'bytes': 1000, 'sha': 'match'}));
    return {'rows': rows};
  }

  Future<Object?> _redirects(GoldenCase c) async {
    final rows = <Object?>[];
    for (final r in ((c.expected! as Map)['rows'] as List).cast<Map<String, Object?>>()) {
      final hops = (r['hops']! as List).cast<String>();
      var answers = 0;
      HttpAns handler(HttpReq q) {
        answers++;
        final at = hops.indexOf(q.url.toString());
        if (at >= 0 && at < hops.length - 1) return HttpAns.bytes(302, {'location': hops[at + 1]}, const []);
        return HttpAns.bytes(200, {}, utf8.encode(signedList()));
      }

      final t = FakeTransport(handler);
      final first = hops.first;
      final src = UpdateSource(updateUrl: first);
      String result;
      try {
        await _updater(source: src, plain: t).check(current: '0.2.33', rid: 'win-x64', lastPublished: '', onPublished: (_) {}, onLooked: (_) {});
        result = 'read';
      } on LookError catch (e) {
        final refusedHttp = t.sent.isNotEmpty && hops.indexOf(t.sent.last.url.toString()) + 1 < hops.length &&
            hops[hops.indexOf(t.sent.last.url.toString()) + 1].startsWith('http:');
        if (refusedHttp) {
          result = 'error (http is not allowed)';
        } else if (answers == 6) {
          result = 'error after the 6th answer is a redirect (at most ${Updater.maxHops} followed)';
        } else {
          result = 'error: $e';
        }
      }
      rows.add({'hops': hops, 'result': result});
    }
    return {'rows': rows};
  }

  Future<Object?> _swap(GoldenCase c) async {
    final clock = FakeClock();
    MemFs fresh() => MemFs()..write(exePath, utf8.encode('old program'));
    final e = fresh()..failMoves[exePath] = 3;
    clock.slept.clear();
    final retried = await Updater.retry(clock, () => e.move(exePath, '$exePath.old')) &&
        clock.slept.length == 3 && clock.slept.every((x) => x.inMilliseconds == 500);
    final f = fresh()..failMoves[exePath] = 25;
    final gaveUp = !await Updater.retry(clock, () => f.move(exePath, '$exePath.old')) && f.moves == 20;
    final rows = [
      if (retried && gaveUp) {'retry': 'each move up to 20 times, 500 ms apart, on in-use or access errors; any other error stops the step'},
    ];
    bool can(String program, {bool exists = true, bool writable = true}) {
      final fs = MemFs();
      if (exists) fs.write(program, const [1]);
      if (!writable) fs.readOnlyDirs.add(parentOf(program));
      return Updater(
              source: UpdateSource(updateUrl: ''), plain: FakeTransport((_) => jsonAns(404, {})),
              fs: fs, clock: clock, program: program, pid: 1, userAgent: 'x')
          .canReplace;
    }

    return {
      'rows': rows,
      'canReplace': {
        'run through dotnet': can('C:/tools/dart/bin/dart.exe'),
        'program file missing': can(exePath, exists: false),
        'folder not writable': can(exePath, writable: false),
        'published program in a writable folder': can(exePath),
      },
      'cannot': Updater.cannotReplace,
    };
  }

  Object? _flow() {
    final now = DateTime.utc(2026, 11, 27, 12);
    final old = now.subtract(const Duration(hours: 21)).toIso8601String();
    bool auto({String a = '', String last = '', bool game = false, bool can = true, bool looking = false}) =>
        UpdateFlow.autoLook(updateAuto: a, lastCheck: last.isEmpty ? old : last, now: now, gameRunning: game, canReplace: can, looking: looking);
    final conds = [
      if (auto() && !auto(a: '0')) 'update.auto is not 0',
      if (!auto(last: now.subtract(const Duration(hours: 19)).toIso8601String()) && auto(last: 'garbage')) 'update.lastCheck 20 h or more ago (or unreadable)',
      if (!auto(game: true)) 'no game running',
      if (!auto(can: false)) 'the program can replace itself',
      if (!auto(looking: true)) 'no look running',
    ];
    final g = UpdateGuard(fs: MemFs()..write('$dataPath/update-bad.txt', utf8.encode('0.3.0\n')), dataDir: dataPath, exe: exePath, clock: FakeClock());
    return {
      'auto': {'after start': '${UpdateFlow.firstLook.inSeconds} s', 'only if': conds},
      'manual': {
        'always': g.shouldOffer('0.3.0', manual: true) && !g.shouldOffer('0.3.0', manual: false),
        'upToDate': UpdateFlow.upToDate('VERSION'),
        'error': UpdateFlow.lookFailed('REASON'),
        'badVersion': 'offered with: ${UpdateGuard.badVersionLine}',
      },
      'dialog': {
        'title': UpdateFlow.title,
        'lines': [UpdateFlow.available('V'), UpdateFlow.youHave('X', 'SIZE')],
        'buttons': UpdateFlow.buttons,
        'progress': [UpdateFlow.downloading('NN'), UpdateFlow.installing],
        'failure': UpdateFlow.failed('REASON'),
      },
    };
  }

  Object? _release(GoldenCase c) {
    final exe = Uint8List.fromList(List<int>.generate(5000, (i) => i & 255));
    final now = DateTime.now().toUtc();
    final notes = ReleaseManifest.readNotes(c.inputMap['notesFile']! as String);
    final p = jsonDecode(utf8.decode(ReleaseManifest.payload(
        version: '0.3.0', baseUrl: 'https://github.com/o/r/releases/download/v0.3.0', files: {'win-x64': ('reHLSW.exe', exe)}, notes: notes, now: now))) as Map;
    final f = (p['files'] as Map)['win-x64'] as Map;
    String two(int n) => n.toString().padLeft(2, '0');
    if (p['published'] == '${now.year}-${two(now.month)}-${two(now.day)}') p['published'] = 'UTC date of the run';
    final untilDt = now.add(const Duration(days: 180));
    final wantUntil = '${untilDt.year}-${two(untilDt.month)}-${two(untilDt.day)}T${two(untilDt.hour)}:${two(untilDt.minute)}:${two(untilDt.second)}Z';
    if (p['until'] == wantUntil) p.remove('until');
    if (f['size'] == exe.length) f['size'] = 'file size';
    if (f['sha256'] == sha256Hex(exe)) f['sha256'] = 'lower hex';
    bool refused(void Function() f) {
      try {
        f();
        return false;
      } on DataError {
        return true;
      }
    }

    Uint8List pay({String base = 'https://x.example', List<UpdateNote> n = const [], String rid = 'win-x64'}) =>
        ReleaseManifest.payload(version: '0.3.0', baseUrl: base, files: {rid: ('a.exe', exe)}, notes: n, now: now);
    final big = [for (var i = 0; i < 20; i++) UpdateNote('0.2.$i', '\u0416' * 1500)];
    return {
      'payload': p,
      'refused': [
        if (refused(() => pay(base: 'http://x.example'))) 'BASEURL not https',
        if (refused(() => ReleaseManifest.sign(pay(), Platform.environment['REHLSW_UPDATE_KEY_NOT_SET']))) 'REHLSW_UPDATE_KEY missing',
        if (refused(() => pay(n: big))) 'a payload over 48 KiB',
        if (refused(() => ReleaseManifest.readNotes('## 0.3.0\na\n## 0.3.0\nb')) && refused(() => ReleaseManifest.readNotes('## 0.3\na')))
          'a notes version twice or not N.N.N',
        if (refused(() => ReleaseManifest.readNotes('## 0.3.0\n${'x' * 1501}')) &&
            refused(() => ReleaseManifest.readNotes('## 0.3.0\n${List.filled(41, 'l').join('\n')}')))
          'notes over 1500 characters or 40 lines',
      ],
      'keys': refused(() => pay(rid: 'osx-x64')) && !refused(() => pay(rid: 'linux-x64')) ? 'win-x64 and linux-x64 only' : 'other',
    };
  }

  /// 14 U1, U44: update.url, else the release list on GitHub, never backend.url; GitHub's redirect to its asset host passes.
  Future<Object?> _releaseList(GoldenCase c) async {
    final exp = c.expected! as Map;
    final rows = [
      for (final r in (exp['rows'] as List).cast<Map<String, Object?>>())
        {
          'backendUrl': r['backendUrl'], 'updateUrl': r['updateUrl'], 'releaseUrl': r['releaseUrl'],
          'source': UpdateSource(updateUrl: r['updateUrl']! as String, releaseUrl: r['releaseUrl']! as String).list,
        },
    ];
    final hops = ((exp['redirect of the release list'] as Map)['hops'] as List).cast<String>();
    final t = FakeTransport((q) => q.url.toString() == hops[0]
        ? HttpAns.bytes(302, {'location': hops[1]}, const [])
        : HttpAns.bytes(200, {}, utf8.encode(signedList())));
    String result;
    try {
      await _updater(source: UpdateSource(updateUrl: '', releaseUrl: hops[0]), plain: t)
          .check(current: '0.2.33', rid: 'win-x64', lastPublished: '', onPublished: (_) {}, onLooked: (_) {});
      result = t.sent.map((q) => q.url.toString()).join(' ') == hops.join(' ') ? 'read' : 'other hops';
    } on Object catch (e) {
      result = 'error: $e';
    }
    return {'rows': rows, 'redirect of the release list': {'hops': hops, 'result': result}};
  }
}
