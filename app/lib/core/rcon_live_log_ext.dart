part of 'rcon.dart';

/// Live-log lifecycle, UPnP port mapping, 15-second firewall diagnosis, chat parsing, and match export for [RconController].
extension RconControllerLiveLog on RconController {
  Future<String?> _setupUpnpMapping(String localIp, int localPort, String proto) async {
    final ep = await _upnpClient.discover();
    if (ep == null) {
      throw const RconError('UPnP gateway not found on the local router.');
    }
    final extIp = await _upnpClient.getExternalIp(ep);
    if (extIp == null || extIp.isEmpty) {
      throw const RconError('UPnP gateway did not return an external IP address.');
    }
    final lease = UpnpLeaseManager(_upnpClient, ep);
    final ok = await lease.mapPort(
      externalPort: localPort,
      internalPort: localPort,
      internalClient: localIp,
      protocol: proto,
    );
    if (!ok) {
      await lease.close();
      throw RconError('UPnP port mapping failed for $proto $localPort.');
    }
    _upnpLease = lease;
    return '$extIp:$localPort';
  }

  /// Start live log (UDP for GoldSrc/Source, HTTP for CS2) with optional fixed bind port, UPnP, and 15s diagnosis.
  Future<void> startLog() async {
    if (logging || _startingLog) {
      return;
    }
    final adv = logAddress.trim();
    final advErr = rconAdvertiseError(adv);
    if (advErr != null) {
      _say(advErr, bad: true);
      return;
    }
    _startingLog = true;
    try {
      if (adv.isNotEmpty || passwords.logAddress().isNotEmpty) {
        passwords.setLogAddress(adv);
      }
      final ml = MatchLog()
        ..server = row?.row.name ?? ''
        ..defaultMap = row?.row.map ?? '';
      ml.onFinished = _saved;
      final at = log.length;
      var isHttp = false;
      var port = logBindPort;
      var proto = 'udp';
      final logSession = ++_logSession;
      final ok = await _guard((l) async {
        if (l is RconLogAdvertise) {
          (l as RconLogAdvertise).advertiseAddress = adv;
        }
        if (l is RconLogConfig) {
          final cfg = l as RconLogConfig;
          cfg
            ..bindPort = logBindPort
            ..addressMode = logMode
            ..gameId = _gameIdOf(row)
            ..appId = row?.rec.appId ?? 0
            ..beforeLogRegister = (logMode == RconLogAddressMode.internet && upnpEnabled) ? _setupUpnpMapping : null;
        }
        final where = await l.startLog((line) => _logLine(line, logSession), ml);
        final token = extractHttpLogToken(where);
        if (token != null) {
          _secretLog.hide(token);
        }
        if (!identical(_link, l)) {
          _logSession++;
          await l.stopLog();
          _closeUpnp();
          throw const RconError(rconLostMessage);
        }
        logWhere = _redactLine(where);
        if (l is RconLogConfig) {
          final cfg = l as RconLogConfig;
          isHttp = cfg.isHttpLog;
          port = cfg.listeningPort;
          proto = cfg.listeningProtocol;
        } else {
          port = _portFromWhere(where);
        }
      });
      if (ok && !_disposed && logSession == _logSession) {
        _matchLog = ml;
        logging = true;
        loggingHttp = isHttp;
        _listeningPort = port;
        _listeningProtocol = proto;
        _logLinesReceived = 0;
        _lastLogMap = row?.row.map ?? '';
        final note = isHttp
            ? 'Listening HTTP on $logWhere. CS2 posts log batches to this HTTP endpoint.'
            : 'Listening on $logWhere. The server sends its log here as long as it can reach this computer (LAN, or a forwarded UDP port).';
        log.insert(at.clamp(0, log.length), note);
        _scheduleNoLogDiagnosis();
        _notify();
      } else {
        _logSession++;
        _closeUpnp();
      }
    } finally {
      _startingLog = false;
    }
  }

  static int _portFromWhere(String where) {
    final uri = Uri.tryParse(where);
    if (uri != null && uri.hasPort) {
      return uri.port;
    }
    final c = where.lastIndexOf(':');
    return c >= 0 ? (int.tryParse(where.substring(c + 1)) ?? 0) : 0;
  }

  void _scheduleNoLogDiagnosis() {
    _cancelNoLogTimer();
    if (_disposed || _listeningPort <= 0) {
      return;
    }
    final session = _session;
    _noLogTimer = Timer(noLogTimeout, () {
      _noLogTimer = null;
      if (_disposed || !logging || _session != session || _logLinesReceived > 0) {
        return;
      }
      unawaited(_runNoLogDiagnosis(session));
    });
  }

  Future<void> _runNoLogDiagnosis(int session) async {
    try {
      final diag = await _firewallChecker(port: _listeningPort, protocol: _listeningProtocol);
      if (_disposed || !logging || _session != session || _logLinesReceived > 0) {
        return;
      }
      for (final line in formatNoLogDiagnosis(
        diagnosis: diag,
        listeningWhere: logWhere,
        isHttp: loggingHttp,
        mode: logMode,
      )) {
        _logAdd(line);
      }
      _notify();
    } on Object {
      // diagnostic never throws
    }
  }

  void _scheduleLogNotify() {
    if (_disposed || _logNotifyTimer != null) {
      return;
    }
    _logNotifyTimer = Timer(const Duration(milliseconds: 50), () {
      _logNotifyTimer = null;
      _notify();
    });
  }

  void _cancelLogNotify() {
    _logNotifyTimer?.cancel();
    _logNotifyTimer = null;
  }

  void _logLine(String raw, int logSession) {
    if (_disposed || !logging || logSession != _logSession) {
      return;
    }
    final s = _redactLine(raw);
    _logLinesReceived++;
    if (_noLogTimer != null) {
      _cancelNoLogTimer();
    }
    final serverKey = row?.key ?? _connKey;
    if (archiveLogs && serverKey.isNotEmpty) {
      _archiver.appendLog(serverKey, s);
    }
    final chat = parseRconChatLine(s);
    if (chat != null) {
      chatMessages.add(chat);
      chatRevision++;
      if (chatMessages.length > RconController._maxChatMessages) {
        chatMessages.removeRange(0, chatMessages.length - RconController._maxChatMessages);
      }
      if (archiveLogs && serverKey.isNotEmpty) {
        _archiver.appendChat(serverKey, chat);
      }
      if (chat.isAdminAlert) {
        lastAdminAlert = chat;
        unreadAdminAlerts++;
        status = 'Admin alert from ${chat.sender}: ${chat.text}';
        statusBad = false;
        onAdminAlert?.call(chat);
      }
    }
    if (relogOnMapChange && logging) {
      final nextMap = parseLogStartedMap(s);
      if (nextMap != null && nextMap.isNotEmpty && nextMap != _lastLogMap) {
        _lastLogMap = nextMap;
        final l = _link;
        if (l is RconLogConfig) {
          unawaited((l as RconLogConfig).relog().catchError((Object _) {}));
        }
      }
    }
    _logAdd(s);
  }

  void _logAdd(String s, {bool immediate = false}) {
    log.add(s);
    logRevision++;
    if (log.length > 3000) {
      log.removeRange(0, log.length - 3000);
    }
    if (immediate) {
      _cancelLogNotify();
      _notify();
    } else {
      _scheduleLogNotify();
    }
  }

  void _saved(GameMatch m) {
    _last = m;
    if (m.players.any((p) => p.kills > 0) || m.rounds > 0) {
      matches?.save(m);
    }
  }

  void _endMatch() {
    final ml = _matchLog;
    _matchLog = null;
    if (ml == null) {
      return;
    }
    ml.stop();
  }

  /// Stop log (R31): ends the match, stops HTTP/UDP listener, flushes archive, and releases any active UPnP mapping.
  Future<void> stopLog() async {
    if (!logging) {
      return;
    }
    final l = _link;
    _logSession++;
    logging = false;
    loggingHttp = false;
    _listeningPort = 0;
    _cancelNoLogTimer();
    final lease = _upnpLease;
    _upnpLease = null;
    final ml = _matchLog;
    _matchLog = null;
    try {
      await l?.stopLog();
    } on Object {
      // the server is gone
    }
    try {
      await lease?.close();
    } on Object {
      // router unreachable
    }
    ml?.stop();
    unawaited(_archiver.flush());
    _logAdd('Log stopped.', immediate: true);
  }

  /// The CSV of the shown match next to its JSON (R33); the path or "".
  String exportCsv() {
    final m = match;
    final s = matches;
    if (m == null || s == null) {
      return '';
    }
    final p = s.exportCsv(m);
    status = p.isEmpty ? 'The CSV could not be written.' : 'Saved $p';
    statusBad = p.isEmpty;
    _notify();
    return p;
  }
}
