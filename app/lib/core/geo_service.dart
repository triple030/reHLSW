import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ChangeNotifier, kIsWeb;
import 'package:flutter/painting.dart' show Rect;
import 'package:flutter/services.dart' show AssetBundle;
import 'package:rehlsw_core/rehlsw_core.dart' show GeoLocation, GeoRegion, OfflineGeoIp, ServerRow;

import 'geo_loader_io.dart' if (dart.library.js_interop) 'geo_loader_web.dart';

/// Layout metadata parsed from `assets/icons/flags_atlas.json`.
class FlagAtlasMeta {
  const FlagAtlasMeta({
    required this.tileWidth,
    required this.tileHeight,
    required this.columns,
    required this.codes,
  });

  final int tileWidth;
  final int tileHeight;
  final int columns;
  final Map<String, int> codes;

  static FlagAtlasMeta? fromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return null;
    }
    final tw = decoded['tileWidth'];
    final th = decoded['tileHeight'];
    final cols = decoded['columns'];
    final rawCodes = decoded['codes'];
    if (tw is! int || th is! int || cols is! int || tw <= 0 || th <= 0 || cols <= 0 || rawCodes is! Map) {
      return null;
    }
    final map = <String, int>{};
    for (final entry in rawCodes.entries) {
      final k = entry.key;
      final v = entry.value;
      if (k is String && v is int && k.length == 2 && v >= 0) {
        map[k.toUpperCase()] = v;
      }
    }
    return FlagAtlasMeta(tileWidth: tw, tileHeight: th, columns: cols, codes: map);
  }

  Rect? rectFor(String countryCode) {
    final idx = codes[countryCode.trim().toUpperCase()];
    if (idx == null) {
      return null;
    }
    final col = idx % columns;
    final row = idx ~/ columns;
    return Rect.fromLTWH(
      (col * tileWidth).toDouble(),
      (row * tileHeight).toDouble(),
      tileWidth.toDouble(),
      tileHeight.toDouble(),
    );
  }
}

/// 100% offline GeoIP lookup and single-decode 3:2 flag atlas service (zero HTTP calls).
class GeoService extends ChangeNotifier {
  GeoService();

  /// Deterministic constructor for tests with injected database and optional atlas.
  GeoService.forTest({
    OfflineGeoIp? db,
    ui.Image? atlas,
    FlagAtlasMeta? meta,
    bool enabled = true,
  }) {
    _db = db;
    _atlas = atlas;
    _meta = meta;
    _enabled = enabled;
    _loaded = true;
  }

  static final GeoService instance = GeoService();

  /// Setting key controlling offline GeoIP lookups (`1` enabled by default).
  static const String enabledSettingKey = 'geo.enabled';

  /// Ordered display labels for all offline geographic regions.
  static List<String> get regionLabels => <String>[for (final r in GeoRegion.values) r.label];

  static const int _cacheLimit = 32768;

  OfflineGeoIp? _db;
  ui.Image? _atlas;
  FlagAtlasMeta? _meta;
  bool _enabled = true;
  bool _loaded = false;
  Future<void>? _loading;
  final Map<String, GeoLocation?> _cache = <String, GeoLocation?>{};

  bool get enabled => _enabled;
  bool get isLoaded => _loaded;
  bool get hasDatabase => _db != null;
  bool get hasAtlas => _atlas != null && _meta != null;
  ui.Image? get atlasImage => _atlas;
  FlagAtlasMeta? get atlasMeta => _meta;

  /// Enables or disables offline GeoIP lookups immediately across all rows and listeners.
  void setEnabled(bool value, {bool syncGlobalHook = true}) {
    if (_enabled == value) {
      if (syncGlobalHook) {
        _syncRowHook();
      }
      return;
    }
    _enabled = value;
    _cache.clear();
    if (syncGlobalHook) {
      _syncRowHook();
    }
    notifyListeners();
    if (kIsWeb && value && !_loaded) {
      unawaited(ensureLoaded(syncGlobalHook: syncGlobalHook));
    }
  }

  void _syncRowHook() {
    ServerRow.setGeoLookup(_enabled && _db != null ? lookup : null);
  }

  /// Loads `data/geo/geoip.rgeo.gz`, `assets/icons/flags_atlas.json`, and `assets/icons/flags_atlas.png` once asynchronously.
  Future<void> ensureLoaded({
    AssetBundle? bundle,
    String? baseDir,
    bool decodeAtlas = true,
    bool syncGlobalHook = true,
  }) {
    if (_loaded) {
      if (syncGlobalHook) {
        _syncRowHook();
      }
      return Future<void>.value();
    }
    return _loading ??= _loadAll(
      bundle: bundle,
      baseDir: baseDir,
      decodeAtlas: decodeAtlas,
      syncGlobalHook: syncGlobalHook,
    );
  }

  Future<void> _loadAll({
    AssetBundle? bundle,
    String? baseDir,
    required bool decodeAtlas,
    required bool syncGlobalHook,
  }) async {
    try {
      // a browser loads the small atlas beside the database and shows it at once
      final flags = kIsWeb ? _loadFlags(bundle: bundle, baseDir: baseDir, decodeAtlas: decodeAtlas) : null;
      try {
        final raw = _db != null ? null : await readGeoDatabase(bundle: bundle, baseDir: baseDir);
        if (raw != null && raw.isNotEmpty) {
          _db = OfflineGeoIp.fromBytes(raw);
          _cache.clear();
        }
      } on Object {
        // Keep flag loading independent if GeoIP database is unavailable or corrupt.
      }
      await (flags ?? _loadFlags(bundle: bundle, baseDir: baseDir, decodeAtlas: decodeAtlas));
    } finally {
      // a fetch can fail now and work later: the next call asks for what is missing
      _loaded = !kIsWeb || (hasDatabase && (hasAtlas || !decodeAtlas));
      _loading = null;
      if (syncGlobalHook) {
        _syncRowHook();
      }
      notifyListeners();
    }
  }

  Future<void> _loadFlags({AssetBundle? bundle, String? baseDir, required bool decodeAtlas}) async {
    if (hasAtlas) {
      return;
    }
    try {
      final (metaBytes, pngBytes) = await (
        readFlagsMeta(bundle: bundle, baseDir: baseDir),
        decodeAtlas ? readFlagsAtlas(bundle: bundle, baseDir: baseDir) : Future<Uint8List?>.value(),
      ).wait;
      if (metaBytes != null && metaBytes.isNotEmpty) {
        _meta = FlagAtlasMeta.fromJsonString(utf8.decode(metaBytes, allowMalformed: true));
      }
      if (decodeAtlas && _meta != null) {
        if (pngBytes != null && pngBytes.isNotEmpty) {
          final codec = await ui.instantiateImageCodec(pngBytes);
          try {
            final frame = await codec.getNextFrame();
            _atlas = frame.image;
          } finally {
            codec.dispose();
          }
          if (kIsWeb) {
            notifyListeners();
          }
        }
      }
    } on Object {
      // Fail quietly when flag atlas assets are unavailable in isolated environments.
    }
  }

  /// Resolves [host] (IPv4 or IPv4-mapped IPv6) offline in O(log n) with bounded caching.
  GeoLocation? lookup(String host) {
    if (!_enabled) {
      return null;
    }
    final db = _db;
    final key = host.trim();
    if (db == null || key.isEmpty) {
      return null;
    }
    if (_cache.containsKey(key)) {
      return _cache[key];
    }
    final hit = db.lookup(key);
    if (_cache.length >= _cacheLimit) {
      _cache.clear();
    }
    _cache[key] = hit;
    return hit;
  }

  /// Returns the source tile rectangle inside [atlasImage] for ISO-3166-1 alpha-2 [countryCode].
  Rect? flagSrcRect(String countryCode) {
    if (countryCode.isEmpty) {
      return null;
    }
    return _meta?.rectFor(countryCode);
  }

  /// Enriches [row] with resolved `countryCode`, `countryName`, and `geoRegion` when available.
  ServerRow enrich(ServerRow row) {
    if (!_enabled || row.countryCode.isNotEmpty || row.host.isEmpty) {
      return row;
    }
    final hit = lookup(row.host);
    if (hit == null) {
      return row;
    }
    return row.copyWithMeta(
      countryCode: hit.countryCode,
      countryName: hit.countryName,
      geoRegion: hit.regionLabel,
    );
  }
}
