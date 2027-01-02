/// Platform-split local map preview loader (desktop VPK/PK3/IWD/loose loader, no-op stub on Web Lite).
library;

import 'dart:ui' as ui;

import 'map_preview_io.dart' if (dart.library.js_interop) 'map_preview_web.dart' as impl;

export 'map_preview_catalog.dart'
    show
        MapPreviewKind,
        MapPreviewSpec,
        libraryInstallDirsFor,
        mapPreviewSpecFor,
        mapPreviewSpecs,
        normalizeMapPreviewGameKey,
        resolveMapshotGameKey,
        sanitizeMapshotSegment,
        squareDisplayAspectFor,
        userMapshotCandidates,
        wardogsMapshotCandidates;

/// Loads local map preview images on desktop platforms, returning null on web or when assets are unavailable.
/// Every non-null [ui.Image] returned by [load] or [cached] is a fresh clone owned by the caller and must be
/// disposed when no longer painted.
abstract final class MapPreviewLoader {
  /// Configures the reHLSW user data directory so `<userDataDir>/mapshots/<gameKey>/` is checked for local previews.
  static void setUserDataDir(String? dir) => impl.setMapPreviewUserDataDir(dir);

  /// Sets the user data directory only if no directory has been explicitly configured yet.
  static void setDefaultUserDataDir(String? dir) => impl.setDefaultMapPreviewUserDataDir(dir);

  /// Configures the read-only shipped data directory so `<shippedDataDir>/mapshots/<gameKey>/` is used as a fallback.
  static void setShippedDataDir(String? dir) => impl.setMapPreviewShippedDataDir(dir);

  /// Sets the shipped data directory only if no directory has been explicitly configured yet.
  static void setDefaultShippedDataDir(String? dir) => impl.setDefaultMapPreviewShippedDataDir(dir);

  static bool supportsGame(String game) => impl.supportsMapPreviewGame(game);

  /// True once the local asset index for [game] is ready and non-empty.
  static bool hasLocalAssets(String game) => impl.hasLocalMapPreviewAssets(game);

  static ui.Image? cached(String game, String map, {String sky = ''}) =>
      impl.cachedMapPreview(game, map, sky: sky);

  static Future<ui.Image?> load(
    String game,
    String map, {
    String sky = '',
    List<String> candidateDirs = const <String>[],
  }) =>
      impl.loadMapPreview(game, map, sky: sky, candidateDirs: candidateDirs);

  static void setTestLoader(Future<ui.Image?> Function(String game, String map)? loader) =>
      impl.setTestMapPreviewLoader(loader);

  static void clearCache() => impl.clearMapPreviewCache();
}
