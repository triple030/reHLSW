/// 100% local offline GeoIP lookup using compact RGEO v1/v2 binary formats (zero HTTP requests).
library;

import 'dart:typed_data';

import '../common/int_math.dart';
import '../common/ip.dart' show parseIPv4, v4OfAny;
import 'geo_countries.dart';

export 'geo_countries.dart';

/// Resolved offline geographic metadata for an IPv4 address.
class GeoLocation {
  const GeoLocation({
    required this.countryCode,
    required this.countryName,
    required this.regionKey,
    required this.regionLabel,
  });

  final String countryCode;
  final String countryName;
  final String regionKey;
  final String regionLabel;

  Map<String, Object?> toJson() => <String, Object?>{
        'countryCode': countryCode,
        'countryName': countryName,
        'regionKey': regionKey,
        'regionLabel': regionLabel,
      };

  @override
  bool operator ==(Object other) =>
      other is GeoLocation &&
      other.countryCode == countryCode &&
      other.countryName == countryName &&
      other.regionKey == regionKey &&
      other.regionLabel == regionLabel;

  @override
  int get hashCode => Object.hash(countryCode, countryName, regionKey, regionLabel);

  @override
  String toString() => '$countryCode ($countryName, $regionLabel)';
}

/// One inclusive IPv4 range entry used when building an RGEO database.
class GeoIpRange {
  const GeoIpRange(this.start, this.end, this.countryCode);

  final int start;
  final int end;
  final String countryCode;

  @override
  bool operator ==(Object other) =>
      other is GeoIpRange && other.start == start && other.end == end && other.countryCode == countryCode;

  @override
  int get hashCode => Object.hash(start, end, countryCode);
}

/// Compact offline IPv4 GeoIP database supporting RGEO v1 and RGEO v2 binary buffers.
///
/// RGEO v1 layout (all fixed integers big-endian):
/// - Header (12 bytes): magic "RGEO" (4B), version = 1 (1B), flags (1B), reserved (2B), uint32 recordCount (4B)
/// - Records (recordCount * 10 bytes, sorted ascending by start): uint32 start, uint32 end, uint16 CC
///
/// RGEO v2 layout (delta + LEB128 varint compressed):
/// - Header:
///   - bytes 0..3: ASCII magic "RGEO"
///   - byte 4: version = 2
///   - bytes 5..6: uint16 big-endian ccTableLen
///   - next ccTableLen * 2 bytes: 2-byte uppercase ASCII country codes
///   - next 4 bytes: uint32 big-endian rangeCount
/// - Records (rangeCount entries, sorted ascending by start):
///   - LEB128 startDelta = start - prevEnd (prevEnd = 0 for first entry)
///   - LEB128 span = end - start
///   - uint8 ccIdx when ccTableLen <= 256, else LEB128 ccIdx
class OfflineGeoIp {
  OfflineGeoIp._(this._starts, this._ends, this._ccs, {required this.version})
      : recordCount = _starts.length;

  static const List<int> magic = [0x52, 0x47, 0x45, 0x4F]; // "RGEO"
  static const int formatVersionV1 = 1;
  static const int formatVersionV2 = 2;
  static const int formatVersion = formatVersionV2;
  static const int headerSize = 12;
  static const int recordSize = 10;

  final Uint32List _starts;
  final Uint32List _ends;
  final Uint16List _ccs;
  final int recordCount;
  final int version;

  /// Loads an RGEO v1 or v2 binary buffer into compact typed lists for O(log n) binary search.
  factory OfflineGeoIp.fromBytes(Uint8List bytes) {
    if (bytes.length < 5) {
      throw const FormatException('RGEO buffer too short.');
    }
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != magic[i]) {
        throw const FormatException('Invalid RGEO magic header.');
      }
    }
    final version = bytes[4];
    if (version == formatVersionV1) {
      return _fromV1Bytes(bytes);
    }
    if (version == formatVersionV2) {
      return _fromV2Bytes(bytes);
    }
    throw FormatException('Unsupported RGEO version: $version.');
  }

  static OfflineGeoIp _fromV1Bytes(Uint8List bytes) {
    if (bytes.length < headerSize) {
      throw const FormatException('RGEO v1 buffer too short.');
    }
    final data = ByteData.sublistView(bytes);
    final count = data.getUint32(8, Endian.big);
    final expectedLen = headerSize + count * recordSize;
    if (bytes.length < expectedLen) {
      throw FormatException('Truncated RGEO v1 table: expected $expectedLen bytes, got ${bytes.length}.');
    }
    final starts = Uint32List(count);
    final ends = Uint32List(count);
    final ccs = Uint16List(count);
    var off = headerSize;
    for (var i = 0; i < count; i++) {
      starts[i] = data.getUint32(off, Endian.big);
      ends[i] = data.getUint32(off + 4, Endian.big);
      ccs[i] = data.getUint16(off + 8, Endian.big);
      off += recordSize;
    }
    return OfflineGeoIp._(starts, ends, ccs, version: formatVersionV1);
  }

  static OfflineGeoIp _fromV2Bytes(Uint8List bytes) {
    final len = bytes.length;
    if (len < 11) {
      throw const FormatException('RGEO v2 header too short.');
    }
    final ccTableLen = (bytes[5] << 8) | bytes[6];
    final countOff = 7 + ccTableLen * 2;
    if (len < countOff + 4) {
      throw const FormatException('Truncated RGEO v2 country table.');
    }
    final ccTable = Uint16List(ccTableLen);
    var pos = 7;
    for (var i = 0; i < ccTableLen; i++) {
      ccTable[i] = (bytes[pos] << 8) | bytes[pos + 1];
      pos += 2;
    }
    final count = (bytes[pos] << 24) | (bytes[pos + 1] << 16) | (bytes[pos + 2] << 8) | bytes[pos + 3];
    pos += 4;

    if (count > (len - pos) ~/ 3) {
      throw FormatException('Truncated RGEO v2 table: $count records cannot fit in ${len - pos} bytes.');
    }
    if (count > 0 && ccTableLen == 0) {
      throw const FormatException('RGEO v2 table has records but an empty country table.');
    }

    final starts = Uint32List(count);
    final ends = Uint32List(count);
    final ccs = Uint16List(count);
    final wideCcIdx = ccTableLen > 256;

    var prevEnd = 0;
    for (var i = 0; i < count; i++) {
      if (pos >= len) {
        throw const FormatException('Truncated RGEO v2 record data.');
      }
      var b = bytes[pos++];
      int startDelta;
      if (b < 0x80) {
        startDelta = b;
      } else {
        startDelta = b & 0x7F;
        var shift = 7;
        while (true) {
          if (pos >= len) throw const FormatException('Truncated RGEO v2 startDelta varint.');
          b = bytes[pos++];
          startDelta = addBits7(startDelta, b, shift);
          if (b < 0x80) break;
          shift += 7;
          if (shift >= 35) throw const FormatException('Overflowing RGEO v2 startDelta varint.');
        }
      }

      if (pos >= len) {
        throw const FormatException('Truncated RGEO v2 span data.');
      }
      b = bytes[pos++];
      int span;
      if (b < 0x80) {
        span = b;
      } else {
        span = b & 0x7F;
        var shift = 7;
        while (true) {
          if (pos >= len) throw const FormatException('Truncated RGEO v2 span varint.');
          b = bytes[pos++];
          span = addBits7(span, b, shift);
          if (b < 0x80) break;
          shift += 7;
          if (shift >= 35) throw const FormatException('Overflowing RGEO v2 span varint.');
        }
      }

      if (pos >= len) {
        throw const FormatException('Truncated RGEO v2 country index.');
      }
      int ccIdx;
      if (!wideCcIdx) {
        ccIdx = bytes[pos++];
      } else {
        b = bytes[pos++];
        if (b < 0x80) {
          ccIdx = b;
        } else {
          ccIdx = b & 0x7F;
          var shift = 7;
          while (true) {
            if (pos >= len) throw const FormatException('Truncated RGEO v2 country index varint.');
            b = bytes[pos++];
            ccIdx |= (b & 0x7F) << shift;
            if (b < 0x80) break;
            shift += 7;
            if (shift >= 21) throw const FormatException('Overflowing RGEO v2 country index varint.');
          }
        }
      }
      if (ccIdx >= ccTableLen) {
        throw FormatException('Out-of-range RGEO v2 country index: $ccIdx >= $ccTableLen.');
      }

      final start = prevEnd + startDelta;
      final end = start + span;
      if (start > 0xFFFFFFFF || end > 0xFFFFFFFF) {
        throw const FormatException('RGEO v2 IPv4 range overflow.');
      }
      starts[i] = start;
      ends[i] = end;
      ccs[i] = ccTable[ccIdx];
      prevEnd = end;
    }

    return OfflineGeoIp._(starts, ends, ccs, version: formatVersionV2);
  }

  /// One [GeoLocation] per country of [isoCountryTable], made when it is first asked for.
  static final Map<String, GeoLocation> _byCode = <String, GeoLocation>{};

  /// Resolves an ISO-3166-1 alpha-2 country code into a [GeoLocation], or null if unknown.
  static GeoLocation? byCountryCode(String code) {
    final known = _byCode[code];
    if (known != null) return known;
    final upper = code.trim().toUpperCase();
    if (upper.length != 2) return null;
    final entry = isoCountryTable[upper];
    if (entry == null) return null;
    return _byCode[upper] ??= GeoLocation(
      countryCode: upper,
      countryName: entry.$1,
      regionKey: entry.$2.key,
      regionLabel: entry.$2.label,
    );
  }

  /// Exports all ranges in sorted order (useful for format conversion and verification).
  List<GeoIpRange> toRanges() => List<GeoIpRange>.generate(recordCount, (i) {
        final cc = _ccs[i];
        return GeoIpRange(
          _starts[i],
          _ends[i],
          String.fromCharCodes([(cc >> 8) & 0xFF, cc & 0xFF]),
        );
      });

  /// Looks up an IPv4 (or IPv4-mapped IPv6) address in O(log n) time.
  GeoLocation? lookup(String ip) {
    final v4 = v4OfAny(ip.trim());
    if (v4 == null) return null;
    final addr = _ipv4ToUint32(v4);
    return lookupUint32(addr);
  }

  /// Looks up an unsigned 32-bit big-endian IPv4 integer in O(log n) time.
  GeoLocation? lookupUint32(int ipv4) {
    if (recordCount == 0 || ipv4 < 0 || ipv4 > 0xFFFFFFFF) return null;
    var lo = 0;
    var hi = recordCount - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >>> 1;
      final start = _starts[mid];
      if (ipv4 < start) {
        hi = mid - 1;
      } else if (ipv4 > _ends[mid]) {
        lo = mid + 1;
      } else {
        final cc = _ccs[mid];
        final code = String.fromCharCodes([(cc >> 8) & 0xFF, cc & 0xFF]);
        return byCountryCode(code);
      }
    }
    return null;
  }

  /// Compiles a DB-IP Country Lite CSV (`ip_start,ip_end,CC`) directly into RGEO bytes (default: v2).
  /// Skips IPv6 rows, unknown (`ZZ`) rows, headers, and malformed lines; sorts and merges adjacent same-country ranges.
  static Uint8List encodeCsv(String dbipCsv, {int version = formatVersion}) {
    final parsed = <GeoIpRange>[];
    for (final rawLine in dbipCsv.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(',');
      if (parts.length < 3) continue;
      final startStr = _stripQuotes(parts[0]);
      final endStr = _stripQuotes(parts[1]);
      final cc = _stripQuotes(parts[2]).toUpperCase();
      if (cc.length != 2 || cc == 'ZZ' || !isoCountryTable.containsKey(cc)) continue;
      final startBytes = parseIPv4(startStr);
      final endBytes = parseIPv4(endStr);
      if (startBytes == null || endBytes == null) continue;
      final start = _ipv4ToUint32(startBytes);
      final end = _ipv4ToUint32(endBytes);
      if (start > end) continue;
      parsed.add(GeoIpRange(start, end, cc));
    }
    return encodeRanges(parsed, version: version);
  }

  /// Sorts, merges contiguous same-country ranges, and serializes [ranges] into RGEO bytes (default: v2).
  static Uint8List encodeRanges(Iterable<GeoIpRange> ranges, {int version = formatVersion}) {
    final sorted = <GeoIpRange>[
      for (final r in ranges)
        if (r.start >= 0 &&
            r.end <= 0xFFFFFFFF &&
            r.start <= r.end &&
            r.countryCode.length == 2 &&
            isoCountryTable.containsKey(r.countryCode.toUpperCase()))
          GeoIpRange(r.start, r.end, r.countryCode.toUpperCase()),
    ]..sort((a, b) {
        final cmp = a.start.compareTo(b.start);
        return cmp != 0 ? cmp : a.end.compareTo(b.end);
      });

    final merged = <GeoIpRange>[];
    for (final r in sorted) {
      if (merged.isEmpty) {
        merged.add(r);
        continue;
      }
      final prev = merged.last;
      if (prev.countryCode == r.countryCode && r.start <= prev.end + 1) {
        if (r.end > prev.end) {
          merged[merged.length - 1] = GeoIpRange(prev.start, r.end, prev.countryCode);
        }
      } else if (r.start <= prev.end) {
        // Overlapping range with a different country: keep the non-overlapping tail if any.
        if (r.end > prev.end) {
          merged.add(GeoIpRange(prev.end + 1, r.end, r.countryCode));
        }
      } else {
        merged.add(r);
      }
    }

    if (version == formatVersionV1) {
      return _encodeV1(merged);
    }
    if (version == formatVersionV2) {
      return _encodeV2(merged);
    }
    throw ArgumentError.value(version, 'version', 'Supported RGEO versions are 1 and 2.');
  }

  static Uint8List _encodeV1(List<GeoIpRange> merged) {
    final out = Uint8List(headerSize + merged.length * recordSize);
    out.setRange(0, 4, magic);
    out[4] = formatVersionV1;
    out[5] = 0;
    final bd = ByteData.sublistView(out);
    bd.setUint16(6, 0, Endian.big);
    bd.setUint32(8, merged.length, Endian.big);

    var off = headerSize;
    for (final r in merged) {
      final cc = ((r.countryCode.codeUnitAt(0) & 0xFF) << 8) | (r.countryCode.codeUnitAt(1) & 0xFF);
      bd
        ..setUint32(off, r.start, Endian.big)
        ..setUint32(off + 4, r.end, Endian.big)
        ..setUint16(off + 8, cc, Endian.big);
      off += recordSize;
    }
    return out;
  }

  static Uint8List _encodeV2(List<GeoIpRange> merged) {
    final freq = <String, int>{};
    for (final r in merged) {
      freq[r.countryCode] = (freq[r.countryCode] ?? 0) + 1;
    }
    final ccList = freq.keys.toList()
      ..sort((a, b) {
        final cmp = freq[b]!.compareTo(freq[a]!);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    final ccToIdx = <String, int>{
      for (var i = 0; i < ccList.length; i++) ccList[i]: i,
    };

    final ccLen = ccList.length;
    final headerBytes = Uint8List(11 + ccLen * 2);
    headerBytes.setRange(0, 4, magic);
    headerBytes[4] = formatVersionV2;
    headerBytes[5] = (ccLen >> 8) & 0xFF;
    headerBytes[6] = ccLen & 0xFF;
    var p = 7;
    for (final code in ccList) {
      headerBytes[p++] = code.codeUnitAt(0) & 0xFF;
      headerBytes[p++] = code.codeUnitAt(1) & 0xFF;
    }
    final count = merged.length;
    headerBytes[p++] = (count >> 24) & 0xFF;
    headerBytes[p++] = (count >> 16) & 0xFF;
    headerBytes[p++] = (count >> 8) & 0xFF;
    headerBytes[p++] = count & 0xFF;

    final out = BytesBuilder(copy: false)..add(headerBytes);
    final wideCcIdx = ccLen > 256;
    var prevEnd = 0;
    for (final r in merged) {
      _writeVarint(out, r.start - prevEnd);
      _writeVarint(out, r.end - r.start);
      final ccIdx = ccToIdx[r.countryCode]!;
      if (wideCcIdx) {
        _writeVarint(out, ccIdx);
      } else {
        out.addByte(ccIdx);
      }
      prevEnd = r.end;
    }
    return out.takeBytes();
  }

  static void _writeVarint(BytesBuilder out, int value) {
    var n = value;
    while (n >= 0x80) {
      out.addByte((n & 0x7F) | 0x80);
      n >>>= 7;
    }
    out.addByte(n);
  }

  static String _stripQuotes(String s) {
    final t = s.trim();
    if (t.length >= 2 && ((t.startsWith('"') && t.endsWith('"')) || (t.startsWith("'") && t.endsWith("'")))) {
      return t.substring(1, t.length - 1).trim();
    }
    return t;
  }

  static int _ipv4ToUint32(List<int> b) =>
      ((b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]) & 0xFFFFFFFF;
}
