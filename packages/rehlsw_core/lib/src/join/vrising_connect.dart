/// V Rising Steamworks connect token encoder (`steam://run/1604030//connect=<token>/`).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/ip.dart';
import '../library/library_fs.dart';

const int vrisingSteamAppId = 1604030;
const int vrisingDefaultPersistenceVersion = 4;

/// Encodes a V Rising StunBase64URL connect token (90 bits LSB-first, 12 bytes, 16 Base64URL chars without `=`).
/// Returns null when [ipv4] is not a valid IPv4 literal or any numeric field is out of range.
String? vrisingConnectToken({
  required String ipv4,
  required int gamePort,
  int queryPort = 0,
  bool expectPassword = false,
  int persistenceVersion = vrisingDefaultPersistenceVersion,
}) {
  final octets = parseIPv4(ipv4);
  if (octets == null) return null;
  if (gamePort < 1 || gamePort > 65535) return null;
  if (queryPort < 0 || queryPort > 65535) return null;
  if (persistenceVersion < 0 || persistenceVersion > 255) return null;

  final bytes = Uint8List(12);
  var bitPos = 0;
  void writeBits(int value, int count) {
    for (var i = 0; i < count; i++) {
      if (((value >> i) & 1) != 0) {
        bytes[bitPos >> 3] |= 1 << (bitPos & 7);
      }
      bitPos++;
    }
  }

  final ip = (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3];
  writeBits(2, 8); // Protocol: SteamIPv4
  writeBits(1, 1); // isNumericIp: true
  writeBits(ip, 32); // IPv4 big-endian value, written LSB-first
  writeBits(gamePort, 16); // uint16 gamePort, LSB-first
  writeBits(0, 8); // SecondaryAddress: None
  writeBits(queryPort, 16); // uint16 queryPort, LSB-first
  writeBits(expectPassword ? 1 : 0, 1);
  writeBits(persistenceVersion, 8);

  return base64Url.encode(bytes).replaceAll('=', '');
}

/// Builds the Steamworks launch URI `steam://run/<appId>//connect=<token>/` for V Rising.
/// Returns null when the address or ports cannot be encoded.
String? vrisingConnectUrl({
  required String ipv4,
  required int gamePort,
  int queryPort = 0,
  bool expectPassword = false,
  int persistenceVersion = vrisingDefaultPersistenceVersion,
  int appId = vrisingSteamAppId,
}) {
  if (appId <= 0) return null;
  final token = vrisingConnectToken(
    ipv4: ipv4,
    gamePort: gamePort,
    queryPort: queryPort,
    expectPassword: expectPassword,
    persistenceVersion: persistenceVersion,
  );
  if (token == null) return null;
  return 'steam://run/$appId//connect=$token/';
}

/// Reads `"PersistenceVersion"` from `<installDir>/VRising_Data/VersionDataSettings.json`.
/// Falls back to [vrisingDefaultPersistenceVersion] (4) when missing, unreadable, or invalid.
int readVRisingPersistenceVersion(LibFs fs, String? installDir) {
  final dir = installDir?.trim() ?? '';
  if (dir.isEmpty) return vrisingDefaultPersistenceVersion;
  final path = pjoin(pjoin(dir, 'VRising_Data'), 'VersionDataSettings.json');
  final raw = fs.read(path, max: 65536);
  if (raw == null || raw.isEmpty) return vrisingDefaultPersistenceVersion;
  try {
    var text = utf8.decode(raw, allowMalformed: true).trim();
    if (text.startsWith('\uFEFF')) text = text.substring(1).trim();
    final parsed = jsonDecode(text);
    if (parsed is! Map) return vrisingDefaultPersistenceVersion;
    final value = parsed['PersistenceVersion'];
    int? ver;
    if (value is int) {
      ver = value;
    } else if (value is num && value == value.toInt()) {
      ver = value.toInt();
    } else if (value is String) {
      ver = int.tryParse(value.trim());
    }
    if (ver != null && ver >= 1 && ver <= 255) return ver;
  } on Object {
    return vrisingDefaultPersistenceVersion;
  }
  return vrisingDefaultPersistenceVersion;
}
