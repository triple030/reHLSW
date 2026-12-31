/// Request signing and clock-skew recovery for the official hosted feed.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/sha256.dart';

/// Canonical HMAC-SHA256 auth for requests to the official hosted static feed.
class FeedAuth {
  FeedAuth({
    required String kid,
    required List<int> keyBytes,
    required String appVersion,
    this.host = officialHost,
  })  : kid = kid.trim(),
        _keyBytes = Uint8List.fromList(keyBytes),
        appVersion = appVersion.trim();

  /// Unconfigured auth for unsigned self-builds.
  FeedAuth.unconfigured({
    String appVersion = '',
    this.host = officialHost,
  })  : kid = '',
        _keyBytes = Uint8List(0),
        appVersion = appVersion.trim();

  /// Builds [FeedAuth] from a base64-encoded 32..64 byte HMAC secret.
  /// Returns an unconfigured instance if [kid], [base64Key], or [appVersion] is invalid.
  factory FeedAuth.fromBase64({
    required String kid,
    required String base64Key,
    required String appVersion,
    String host = officialHost,
  }) {
    final cleanKid = kid.trim();
    final cleanKey = base64Key.trim();
    final cleanVer = appVersion.trim();
    if (!_kidRx.hasMatch(cleanKid) || !_verRx.hasMatch(cleanVer)) {
      return FeedAuth.unconfigured(appVersion: cleanVer, host: host);
    }
    final decoded = decodeBase64Key(cleanKey);
    if (decoded == null) {
      return FeedAuth.unconfigured(appVersion: cleanVer, host: host);
    }
    return FeedAuth(
      kid: cleanKid,
      keyBytes: decoded,
      appVersion: cleanVer,
      host: host,
    );
  }

  static const String protocolPrefix = 'rehlsw-feed-v1';
  static const String officialHost = 'master.rehlsw.workers.dev';
  static const int minKeyBytes = 32;
  static const int maxKeyBytes = 64;
  static const int minClockSkewRetrySec = 240;
  static const int maxClockSkewRetrySec = 86400;

  static final RegExp _kidRx = RegExp(r'^[a-z0-9_-]{1,16}$');
  static final RegExp _verRx = RegExp(r'^[A-Za-z0-9._-]{1,32}$');
  static final RegExp _b64Rx = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

  final String kid;
  final Uint8List _keyBytes;
  final String appVersion;
  final String host;
  int _clockOffsetSec = 0;

  /// Copy of raw HMAC key bytes.
  Uint8List get keyBytes => Uint8List.fromList(_keyBytes);

  /// Session clock offset in seconds (server UTC minus local UTC), updated only after a verified retry.
  int get clockOffsetSec => _clockOffsetSec;

  /// True when key id, raw key bytes (32..64), and app version are all valid.
  bool get isConfigured =>
      _kidRx.hasMatch(kid) &&
      _keyBytes.length >= minKeyBytes &&
      _keyBytes.length <= maxKeyBytes &&
      _verRx.hasMatch(appVersion);

  /// Decodes a standard base64 32..64 byte key, or returns null if malformed or out of bounds.
  static Uint8List? decodeBase64Key(String raw) {
    if (raw.isEmpty || raw.length % 4 != 0 || !_b64Rx.hasMatch(raw)) {
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(raw);
    } on FormatException {
      return null;
    }
    if (bytes.length < minKeyBytes || bytes.length > maxKeyBytes) {
      return null;
    }
    return bytes;
  }

  /// True only for `https://<host>` on default port 443 without userinfo.
  bool isOfficialFeedUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.host.toLowerCase() != host.toLowerCase()) {
      return false;
    }
    final port = uri.hasPort ? uri.port : 443;
    return port == 443;
  }

  /// Builds signed auth headers for [url] when configured and targeting [host].
  /// Returns an empty map for unconfigured builds or any non-official URL.
  Map<String, String> signHeaders({
    required String url,
    required String method,
    required int nowSec,
    int? clockOffsetSec,
  }) {
    if (!isConfigured || !isOfficialFeedUrl(url)) {
      return const <String, String>{};
    }
    final uri = Uri.tryParse(url.trim());
    if (uri == null) {
      return const <String, String>{};
    }
    final pathname = uri.path.isEmpty ? '/' : uri.path;
    final m = method.trim().toUpperCase();
    final tsStr = '${nowSec + (clockOffsetSec ?? _clockOffsetSec)}';
    final canonical = '$protocolPrefix\n$host\n$m\n$pathname\n$tsStr\n$kid\n$appVersion';
    final sig = hmacSha256Hex(_keyBytes, utf8.encode(canonical));
    return <String, String>{
      'X-Rehlsw-Kid': kid,
      'X-Rehlsw-Ts': tsStr,
      'X-Rehlsw-Ver': appVersion,
      'X-Rehlsw-Sig': sig,
      'User-Agent': 'reHLSW/$appVersion',
    };
  }

  /// Computes a candidate session clock offset from an HTTP `Date` response header.
  /// Returns null when the header is missing/invalid, delta is out of `(240s, 86400s]`,
  /// or the current offset already puts the client within 240s of server time.
  int? candidateClockOffsetSec({
    required String? dateHeader,
    required int localSec,
  }) {
    if (!isConfigured) {
      return null;
    }
    final serverSec = parseHttpDateSec(dateHeader);
    if (serverSec == null) {
      return null;
    }
    final effectiveDelta = serverSec - (localSec + _clockOffsetSec);
    if (effectiveDelta.abs() <= minClockSkewRetrySec) {
      return null;
    }
    final candidate = serverSec - localSec;
    if (candidate.abs() > maxClockSkewRetrySec) {
      return null;
    }
    if (_clockOffsetSec == 0 && candidate.abs() <= minClockSkewRetrySec) {
      return null;
    }
    return candidate;
  }

  /// Commits a verified candidate clock offset after a successful retry.
  void commitClockOffsetSec(int offsetSec) {
    if (!isConfigured || offsetSec.abs() > maxClockSkewRetrySec) {
      return;
    }
    _clockOffsetSec = offsetSec;
  }

  /// Adjusts a local UTC timestamp by the verified session clock offset.
  DateTime adjustedUtc(DateTime localUtc) {
    final utc = localUtc.toUtc();
    return _clockOffsetSec == 0 ? utc : utc.add(Duration(seconds: _clockOffsetSec));
  }
}

final RegExp _imfFixdateRx = RegExp(
  r'^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),\s+(\d{2})\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s+GMT$',
);

const Map<String, int> _httpMonths = <String, int>{
  'Jan': 1,
  'Feb': 2,
  'Mar': 3,
  'Apr': 4,
  'May': 5,
  'Jun': 6,
  'Jul': 7,
  'Aug': 8,
  'Sep': 9,
  'Oct': 10,
  'Nov': 11,
  'Dec': 12,
};

/// Parses an RFC 1123 / IMF-fixdate HTTP `Date` header into Unix seconds UTC, or null on invalid input.
int? parseHttpDateSec(String? raw) {
  if (raw == null) {
    return null;
  }
  final m = _imfFixdateRx.firstMatch(raw.trim());
  if (m == null) {
    return null;
  }
  final day = int.tryParse(m.group(1)!);
  final month = _httpMonths[m.group(2)!];
  final year = int.tryParse(m.group(3)!);
  final hour = int.tryParse(m.group(4)!);
  final minute = int.tryParse(m.group(5)!);
  final second = int.tryParse(m.group(6)!);
  if (day == null || month == null || year == null || hour == null || minute == null || second == null) {
    return null;
  }
  if (year < 1970 || year > 2100 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59) {
    return null;
  }
  final dt = DateTime.utc(year, month, day, hour, minute, second);
  if (dt.year != year || dt.month != month || dt.day != day || dt.hour != hour || dt.minute != minute || dt.second != second) {
    return null;
  }
  return dt.millisecondsSinceEpoch ~/ 1000;
}
