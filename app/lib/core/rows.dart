import 'package:rehlsw_core/rehlsw_core.dart';

/// One server of a list as the window holds it: the last record, the address it is asked on, its fake reason.
class ListRow {
  ListRow(ServerRecord rec, {required this.query, int no = 0, this.asked = true, this.online = true, this.title = ''}) : _rec = rec {
    _no = no;
  }

  ServerRecord _rec;

  /// Address of the query (game port or its own query port).
  Endpoint query;

  int _no = 0;

  /// Arrival order (sort ties keep it).
  int get no => _no;
  set no(int v) {
    if (_no != v) {
      _no = v;
      _row = null;
    }
  }

  /// False until the first answer came (players "?").
  bool asked;

  /// False after a query failed.
  bool online;

  bool _pending = false;

  /// 05 L0: listed by a source in a running scan, no answer yet (latency "...", no version).
  bool get pending => _pending;
  set pending(bool v) {
    if (_pending != v) {
      _pending = v;
      _row = null;
    }
  }

  /// Title of a list or history entry (search and export).
  String title;

  /// Reason of the fake rules; null = not fake.
  String? fake;

  /// Last known connected player names (stripped of colour codes) for player/buddy filtering.
  List<String> playerNames = const <String>[];

  void setPlayers(Iterable<PlayerInfo> players, {int reportedCount = -1}) {
    final names = <String>[
      for (final p in players)
        if (p.name.trim().isNotEmpty) Q3Text.plain(p.name),
    ];
    if (names.isEmpty && reportedCount != 0) {
      return;
    }
    playerNames = names;
    _row = null;
  }

  /// Answers of this session, newest last (latency graph, tooltip): 0 = no answer.
  final List<int> pings = <int>[];

  /// When this row was last asked (Lists and History auto refresh).
  DateTime? askedAt;

  /// When its server last answered (Zandronum detail, 06 S13a); null: not in this session.
  DateTime? answeredAt;

  /// The same two moments in running time (05 L32a): how old an answer is never hangs on the system clock.
  Duration? askedMono, answeredMono;

  ServerRow? _row;
  FakeItem? _fakeItem;
  String? _fakeItemFamily;

  ServerRecord get rec => _rec;
  set rec(ServerRecord r) {
    if (r.host != _rec.host || r.port != _rec.port) {
      _key = null;
      _address = null;
    } else if (r.invite != _rec.invite) {
      _key = null;
      _address = null;
    } else if (r.joinCode != _rec.joinCode || r.game != _rec.game || r.gameKey != _rec.gameKey) {
      _address = null;
    }
    _rec = r;
    _row = null;
    _fakeItem = null;
    _fakeItemFamily = null;
  }

  /// Cached [FakeItem] for the current [rec] and [family], cleared whenever [rec] changes.
  FakeItem fakeItem({String family = ''}) {
    final cached = _fakeItem;
    if (cached != null && _fakeItemFamily == family) {
      return cached;
    }
    _fakeItemFamily = family;
    return _fakeItem = fakeItemOf(_rec, family: family);
  }

  /// "host:port" (lower case), an invite only row its invite code (03 rule 23a); made once (L0: 10,000 rows look rows up by it every frame).
  String get key => _key ??= recKey(_rec);
  String? _key;

  /// Display and copyable server address: WARDOGS Join Code, OpenTTD invite code, or `host:port`.
  String get address => _address ??= _displayAddressOf(_rec);
  String? _address;

  /// The core row: filters, sorting, players text (L1, L12).
  ServerRow get row => _row ??= _buildRow();

  ServerRow _buildRow() {
    final botsCert = botsCertain(_rec);
    int? slotsCur;
    int? slotsMax;
    int? humansVal;
    if (!asked) {
      slotsCur = 0;
      slotsMax = 0;
      humansVal = 0;
    } else if (_rec.players >= 0 &&
        _rec.bots >= 0 &&
        _rec.max >= 0 &&
        _rec.players <= 100000000 &&
        _rec.bots <= 100000000 &&
        _rec.max <= 100000000) {
      slotsMax = _rec.max;
      if (_rec.bots > _rec.players) {
        slotsCur = _rec.players + _rec.bots;
        humansVal = slotsCur;
      } else if (_rec.bots > 0 && (_rec.bots < _rec.players || botsCert)) {
        slotsCur = _rec.players;
        humansVal = botsCert ? _rec.players - _rec.bots : _rec.players;
      } else {
        slotsCur = _rec.players;
        humansVal = _rec.players;
      }
    }
    final pingVal = _rec.pingMs <= 0 ? -1 : (_rec.pingMs <= 2147483647 ? _rec.pingMs : null);
    return ServerRow(
      name: _rec.name.isEmpty ? address : _rec.name,
      game: _rec.game,
      players: asked ? playersText(_rec) : '?',
      map: _rec.map,
      latency: _rec.pingMs > 0 ? '${_rec.pingMs}' : '',
      online: online,
      pending: _pending,
      host: _rec.host,
      port: _rec.port,
      title: title,
      locked: _rec.password,
      mode: _rec.mode,
      region: _rec.region,
      queue: _rec.queue,
      qport: _rec.queryPort,
      version: _rec.version,
      folder: _rec.folder,
      proto: _rec.proto,
      invite: _rec.invite,
      joinCode: _rec.joinCode,
      botsByServer: botsCert,
      bots: bots,
      playerNames: playerNames,
      rehldsWon: _rec.rehldsWon,
      no: no,
      pingValue: pingVal,
      slotsCur: slotsCur,
      slotsMax: slotsMax,
      humansValue: humansVal,
    );
  }

  /// Players without bots, bots, slots (as the players text of L12 counts them).
  int get humans => _rec.bots > _rec.players ? _rec.players : (_rec.players - _rec.bots).clamp(0, 1 << 20);
  int get bots => _rec.bots > _rec.players ? _rec.bots : _rec.bots.clamp(0, _rec.players);
  int get total => humans + bots;
  int get slots => _rec.max;
  bool get empty => asked && total == 0;

  int _shownPing = -1;
  int _shownPingLen = 0;

  void _syncShownPing() {
    if (_shownPingLen == pings.length) return;
    var prev = -1;
    var p0 = 0;
    var p1 = 0;
    var p2 = 0;
    for (var i = 0; i < pings.length; i++) {
      p0 = p1;
      p1 = p2;
      p2 = pings[i];
      var best = 0;
      if (p0 > 0) best = p0;
      if (p1 > 0 && (best == 0 || p1 < best)) best = p1;
      if (p2 > 0 && (best == 0 || p2 < best)) best = p2;
      if (best > 0) prev = best;
    }
    _shownPing = prev;
    _shownPingLen = pings.length;
  }

  void _recordPing(int ms) {
    if (_shownPingLen != pings.length) {
      _syncShownPing();
    }
    pings.add(ms);
    if (pings.length > 200) {
      pings.removeRange(0, pings.length - 200);
    }
    final n = pings.length;
    var best = 0;
    final start = n > 3 ? n - 3 : 0;
    for (var i = n - 1; i >= start; i--) {
      final v = pings[i];
      if (v > 0 && (best == 0 || v < best)) {
        best = v;
      }
    }
    if (best > 0) {
      _shownPing = best;
    }
    _shownPingLen = n;
  }

  /// Smoothed latency matching the Preview pane: last [latencyShown] value once at least two samples exist, else [rec.pingMs].
  int get shownPing {
    if (pings.length >= 2) {
      if (_shownPingLen != pings.length) {
        _syncShownPing();
      }
      if (_shownPing > 0) {
        return _shownPing;
      }
    }
    return _rec.pingMs;
  }

  /// A new answer: keeps the shown fields of L26 (map and mode only when sent, ping only above 0).
  void answer(ServerRecord f, {DateTime? at, Duration? mono, bool recordPing = true}) {
    if (recordPing) {
      _recordPing(f.pingMs > 0 ? f.pingMs : 0);
    }
    // A row listed by a master that names the query port (GameSpy and UT2004 games; 05 L0 pending rows) takes the game
    // port of its first answer: with the query port as its address, details and joins would go to the wrong port
    // (UT2004: "The server did not answer"). An answered row keeps its address.
    // Also a row kept in the cache whose address is the very query port the answer names.
    final byQuery = f.port > 0 && f.port != _rec.port && (f.queryPort == _rec.port || (pending && query.port == _rec.port));
    final strippedNew = stripRehldsWonVersion(f.version);
    final strippedCur = stripRehldsWonVersion(_rec.version);
    final degradedP0 = (f.proto == 0 && (strippedNew == 'P0' || strippedNew == '(P0)')) || strippedNew.isEmpty;
    final hasRealVer = strippedCur.isNotEmpty && strippedCur != 'P0' && strippedCur != '(P0)';
    final nextVer = f.version.isEmpty || (degradedP0 && hasRealVer)
        ? _rec.version
        : (isRehldsWonVersion(_rec.version) && !isRehldsWonVersion(f.version) && (f.proto == 0 || f.proto == _rec.proto)
            ? markRehldsWonVersion(f.version)
            : f.version);
    rec = f.copyWith(
      host: _rec.host,
      port: byQuery ? f.port : _rec.port,
      name: f.name.isEmpty ? _rec.name : f.name,
      max: f.max,
      map: f.map.isEmpty ? _rec.map : f.map,
      mode: f.mode.isEmpty ? _rec.mode : f.mode,
      region: f.region.isEmpty ? _rec.region : f.region,
      queue: f.queue,
      version: nextVer,
      folder: f.folder.isEmpty ? _rec.folder : f.folder,
      proto: f.proto > 0 ? f.proto : _rec.proto,
      pingMs: f.pingMs > 0 ? f.pingMs : _rec.pingMs,
      game: f.game.isEmpty ? _rec.game : f.game,
      queryPort: f.queryPort > 0 ? f.queryPort : (byQuery ? query.port : _rec.queryPort),
      joinCode: f.joinCode.isEmpty ? _rec.joinCode : f.joinCode,
      listed: f.listed >= 0 ? f.listed : (f.players >= fakePlayerClaim ? _rec.listed : -1),
      rehldsWon: f.rehldsWon ?? _rec.rehldsWon,
    );
    asked = true;
    online = true;
    pending = false;
    askedAt = at ?? askedAt;
    answeredAt = at ?? answeredAt;
    askedMono = mono ?? askedMono;
    answeredMono = mono ?? answeredMono;
  }

  /// A query that got no answer.
  void silent({DateTime? at, Duration? mono}) {
    _recordPing(0);
    online = false;
    pending = false;
    askedAt = at ?? askedAt;
    askedMono = mono ?? askedMono;
    _row = null;
  }
}

String _lowerHost(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if ((c >= 0x41 && c <= 0x5A) || c >= 0x80) {
      return s.toLowerCase();
    }
  }
  return s;
}

String rowKey(String host, int port) => '${_lowerHost(host)}:$port';

/// The key of a record: its invite code when it has one (no address, 03 rule 23a), else host:port.
String recKey(ServerRecord f) => f.invite.isNotEmpty ? f.invite : rowKey(f.host, f.port);

String _displayAddressOf(ServerRecord r) {
  if (r.host.isEmpty && r.port == 0 && r.invite.isNotEmpty) {
    if (r.gameKey == 'wardogs' || r.game.toLowerCase() == 'wardogs' || validWardogsJoinUrl(r.invite)) {
      final code = wardogsJoinCodeOf(r.joinCode, r.invite);
      if (code.isNotEmpty) return code;
    }
    return r.invite;
  }
  return '${r.host}:${r.port}';
}

/// The query address of a record when its game definition and family are already resolved.
Endpoint queryOfFor(GameDef? d, QueryFamily? fam, ServerRecord f) {
  if (f.queryPort > 0) {
    return Endpoint(f.host, f.queryPort);
  }
  return Endpoint(f.host, d == null || fam == null ? f.port : fam.queryPort(d, f.port));
}

/// The query address of a record: its own query port, else the family's port for the game port.
Endpoint queryOf(Families q, Catalog c, ServerRecord f) {
  if (f.queryPort > 0) {
    return Endpoint(f.host, f.queryPort);
  }
  final d = c.byName(f.game);
  final fam = q.of(d);
  return Endpoint(f.host, d == null || fam == null ? f.port : fam.queryPort(d, f.port));
}

/// Marks the fakes of a list (F1 to F8, light lists skip the farm rules), using [mirrors] for session answers.
void judgeRows(List<ListRow> rows, String game, MirrorNotes? mirrors, {BanList? bans, String gameKey = '', String family = '', bool persistFarms = true}) {
  final items = [for (final r in rows) r.fakeItem(family: family)];
  final why = judgeFakes(items, mirrors: mirrors, farm: !isDoomList(game), persistFarms: persistFarms, gameKey: gameKey);
  for (var i = 0; i < rows.length; i++) {
    final rec = rows[i].rec;
    if (bans != null && bans.isAllowed(rec.host, rec.port)) {
      rows[i].fake = null;
      continue;
    }
    String? reason = bans?.why(rec.host, rec.port, game: gameKey, gamedir: rec.folder, appId: rec.appId) ?? why[i];
    if (reason == null && playersNotBelievable(rec.players, rec.listed)) {
      reason = 'claims ${rec.players} players, player list has ${rec.listed}';
    }
    rows[i].fake = reason;
  }
}

/// A record from the cache file; null when broken. Every text cleaned and cut.
ServerRecord? recordFromJson(Object? j) {
  if (j is! Map) {
    return null;
  }
  String s(String k) => j[k] is String ? j[k] as String : '';
  int n(String k) => j[k] is int ? j[k] as int : 0;
  final host = s('host');
  final port = n('port');
  final invite = s('invite');
  final validInviteOnly = host.isEmpty && port == 0 && (validInviteCode(invite) || validWardogsJoinUrl(invite) || validSs14JoinUrl(invite));
  // a list row is an address a master named: an IPv4 or IPv6 text and nothing else (a host with a line feed would go
  // into Copy address, and any name would be asked again at Quick refresh), or a validated invite-only row.
  if (!validInviteOnly &&
      (host.isEmpty || host.length > 100 || port < 1 || port > 65535 || (v4Bytes(host) == null && parseIPv6(host) == null))) {
    return null;
  }
  return ServerRecord(
    name: s('name'),
    game: s('game'),
    players: n('players').clamp(0, 100000),
    max: n('max').clamp(0, 100000),
    map: s('map'),
    pingMs: n('pingMs').clamp(0, 100000),
    host: host,
    port: port,
    password: j['password'] == true,
    folder: s('folder'),
    proto: n('proto'),
    mode: s('mode'),
    region: s('region'),
    queue: n('queue').clamp(0, 999),
    queryPort: n('queryPort').clamp(0, 65535),
    bots: n('bots').clamp(0, 100000),
    botsByServer: j['botsByServer'] == true,
    version: s('version'),
    appId: n('appId'),
    invite: s('invite'),
    joinCode: s('joinCode'),
    listed: j['listed'] is int ? (j['listed'] as int).clamp(-1, 100000) : -1,
    tv: j['tv'] == true,
    infoOnly: j['infoOnly'] == true,
    rosterHash: s('rosterHash'),
    rehldsWon: RehldsWonInfo.fromJson(j['rehldsWon']),
  ).cleaned();
}

/// A name without Q3 colour codes (02 rule 37).
String plainText(String s) => Q3Text.plain(s);
