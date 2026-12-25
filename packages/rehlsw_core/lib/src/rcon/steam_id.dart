/// Valve SteamID conversion between SteamID2 (`STEAM_0:Y:Z` / `STEAM_1:Y:Z`), SteamID3 (`[U:1:N]`), and SteamID64.
library;

/// Base 64-bit value for individual public Steam accounts (Universe 1, Type 1, Instance 1).
/// 76561197960265728, written as the product a JS number holds exactly.
const int steamId64Base = 0x01100001 * 0x100000000;
const int _maxAccountId = 0xFFFFFFFF;

/// [steamId64Base] as its first 7 and last 10 decimal digits: a SteamID64 needs 57 bits, more than a JS number has, so
/// its text is made and read in these two parts.
const int _baseHead = 7656119, _baseTail = 7960265728, _tailSize = 10000000000;

final RegExp _steam2Rx = RegExp(r'^STEAM_([0-5]):([01]):(\d{1,10})$', caseSensitive: false);
final RegExp _steam3Rx = RegExp(r'^\[?U:1:(\d{1,10})\]?$', caseSensitive: false);
final RegExp _steam64Rx = RegExp(r'^7656\d{13}$');

/// Parsed individual Steam account identifier with conversions across all three Valve formats.
class SteamId {
  const SteamId(this.accountId) : assert(accountId >= 0 && accountId <= _maxAccountId);

  /// 32-bit Steam account number (`N` in `[U:1:N]`, `2*Z + Y` in `STEAM_X:Y:Z`).
  final int accountId;

  /// 64-bit SteamID (`7656119...`). On the web only the nearest JS number: use [steam64String] there.
  int get steam64 => steamId64Base + accountId;

  /// Decimal string of the 64-bit SteamID, exact everywhere.
  String get steam64String {
    final tail = _baseTail + accountId;
    return '${_baseHead + tail ~/ _tailSize}${'${tail % _tailSize}'.padLeft(10, '0')}';
  }

  /// Parity bit `Y` in `STEAM_X:Y:Z` (0 or 1).
  int get y => accountId & 1;

  /// Account half `Z` in `STEAM_X:Y:Z`.
  int get z => accountId >> 1;

  /// Legacy SteamID2 format (`STEAM_0:Y:Z` by default, or `STEAM_1:Y:Z` with `universe: 1`).
  String toSteam2({int universe = 0}) => 'STEAM_$universe:$y:$z';

  /// Classic GoldSrc/Source SteamID2 (`STEAM_0:Y:Z`).
  String get steam2 => toSteam2(universe: 0);

  /// CS:GO / newer Source SteamID2 (`STEAM_1:Y:Z`).
  String get steam2Universe1 => toSteam2(universe: 1);

  /// Modern SteamID3 (`[U:1:N]`).
  String get steam3 => '[U:1:$accountId]';

  /// Steam Community profile URL for this account.
  String get profileUrl => 'https://steamcommunity.com/profiles/$steam64String';

  /// Parses any supported SteamID format (`STEAM_0:Y:Z`, `STEAM_1:Y:Z`, `[U:1:N]`, `U:1:N`, or SteamID64).
  /// Returns null for invalid strings, bots, HLTV, LAN, or pending IDs.
  static SteamId? tryParse(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t.length > 32) return null;

    final m2 = _steam2Rx.firstMatch(t);
    if (m2 != null) {
      final y = int.parse(m2.group(2)!);
      final z = int.tryParse(m2.group(3)!);
      if (z == null || z < 0 || z > (_maxAccountId >> 1)) return null;
      return SteamId((z << 1) | y);
    }

    final m3 = _steam3Rx.firstMatch(t);
    if (m3 != null) {
      final n = int.tryParse(m3.group(1)!);
      if (n == null || n < 0 || n > _maxAccountId) return null;
      return SteamId(n);
    }

    if (_steam64Rx.hasMatch(t)) {
      final acc = (int.parse(t.substring(0, 7)) - _baseHead) * _tailSize + int.parse(t.substring(7)) - _baseTail;
      if (acc < 0 || acc > _maxAccountId) return null;
      return SteamId(acc);
    }

    return null;
  }

  /// Normalizes any SteamID input to its 64-bit decimal string, or null if not a valid SteamID.
  static String? normalize64(String raw) => tryParse(raw)?.steam64String;

  @override
  bool operator ==(Object other) => other is SteamId && other.accountId == accountId;

  @override
  int get hashCode => accountId.hashCode;

  @override
  String toString() => steam64String;
}
