import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// The unpacked GeoIP database (`data/geo/geoip.rgeo.gz`); null when it is not there.
Future<Uint8List?> readGeoDatabase({AssetBundle? bundle, String? baseDir}) async {
  final packed = await _readResource(
    shippedRelPaths: const <String>[
      'data/shipped/geo/geoip.rgeo.gz',
      'data/geo/geoip.rgeo.gz',
      'geo/geoip.rgeo.gz',
    ],
    systemAbsPaths: const <String>[
      '/usr/share/rehlsw/geo/geoip.rgeo.gz',
      '/usr/share/rehlsw/data/shipped/geo/geoip.rgeo.gz',
      '/usr/lib/rehlsw/data/shipped/geo/geoip.rgeo.gz',
    ],
    repoRelPaths: const <String>[
      'data/geo/geoip.rgeo.gz',
      'data/shipped/geo/geoip.rgeo.gz',
      'geo/geoip.rgeo.gz',
    ],
    assetKeys: const <String>[
      '../data/geo/geoip.rgeo.gz',
      'data/geo/geoip.rgeo.gz',
    ],
    bundle: bundle,
    baseDir: baseDir,
  );
  return packed == null || packed.isEmpty ? null : Uint8List.fromList(gzip.decode(packed));
}

/// `flags_atlas.json`.
Future<Uint8List?> readFlagsMeta({AssetBundle? bundle, String? baseDir}) => _readResource(
  shippedRelPaths: const <String>[
    'data/shipped/icons/flags_atlas.json',
    'icons/flags_atlas.json',
    'data/flutter_assets/assets/icons/flags_atlas.json',
    'assets/icons/flags_atlas.json',
  ],
  systemAbsPaths: const <String>[
    '/usr/share/rehlsw/icons/flags_atlas.json',
    '/usr/share/rehlsw/data/shipped/icons/flags_atlas.json',
    '/usr/lib/rehlsw/data/shipped/icons/flags_atlas.json',
  ],
  repoRelPaths: const <String>[
    'assets/icons/flags_atlas.json',
    'data/shipped/icons/flags_atlas.json',
    'icons/flags_atlas.json',
  ],
  assetKeys: const <String>[
    '../assets/icons/flags_atlas.json',
    'assets/icons/flags_atlas.json',
  ],
  bundle: bundle,
  baseDir: baseDir,
);

/// `flags_atlas.png`.
Future<Uint8List?> readFlagsAtlas({AssetBundle? bundle, String? baseDir}) => _readResource(
  shippedRelPaths: const <String>[
    'data/shipped/icons/flags_atlas.png',
    'icons/flags_atlas.png',
    'data/flutter_assets/assets/icons/flags_atlas.png',
    'assets/icons/flags_atlas.png',
  ],
  systemAbsPaths: const <String>[
    '/usr/share/rehlsw/icons/flags_atlas.png',
    '/usr/share/rehlsw/data/shipped/icons/flags_atlas.png',
    '/usr/lib/rehlsw/data/shipped/icons/flags_atlas.png',
  ],
  repoRelPaths: const <String>[
    'assets/icons/flags_atlas.png',
    'data/shipped/icons/flags_atlas.png',
    'icons/flags_atlas.png',
  ],
  assetKeys: const <String>[
    '../assets/icons/flags_atlas.png',
    'assets/icons/flags_atlas.png',
  ],
  bundle: bundle,
  baseDir: baseDir,
);

Future<Uint8List?> _tryReadFile(String path) async {
  final f = File(path);
  try {
    if (f.existsSync()) {
      return await f.readAsBytes();
    }
  } on FileSystemException {
    // Try next candidate.
  }
  return null;
}

/// Resolves shipped offline assets in strict release-first order:
/// 1. Explicit [baseDir] (when provided by callers/tests).
/// 2. Installed/bundled paths directly beside the executable (`data/shipped/...`).
/// 3. System package paths (`/usr/share/rehlsw/...`, `/usr/lib/rehlsw/...`).
/// 4. Repo/development parent directories of the executable and working directory.
/// 5. Flutter [AssetBundle] fallback.
Future<Uint8List?> _readResource({
  required List<String> shippedRelPaths,
  required List<String> systemAbsPaths,
  required List<String> repoRelPaths,
  required List<String> assetKeys,
  AssetBundle? bundle,
  String? baseDir,
}) async {
  final sep = Platform.pathSeparator;

  // 1. Explicit baseDir (unit tests / custom installs).
  if (baseDir != null && baseDir.isNotEmpty) {
    for (final rel in <String>[...shippedRelPaths, ...repoRelPaths]) {
      final bytes = await _tryReadFile('$baseDir$sep$rel');
      if (bytes != null) {
        return bytes;
      }
    }
  }

  // 2. Installed / bundled paths directly beside the running executable (ZIP, setup EXE, .deb, .rpm, Flatpak).
  final exeDir = File(Platform.resolvedExecutable).parent.path;
  for (final rel in shippedRelPaths) {
    final bytes = await _tryReadFile('$exeDir$sep$rel');
    if (bytes != null) {
      return bytes;
    }
  }

  // 3. System package install paths on Linux/Unix.
  if (!Platform.isWindows) {
    for (final abs in systemAbsPaths) {
      final bytes = await _tryReadFile(abs);
      if (bytes != null) {
        return bytes;
      }
    }
  }

  // 4. Development / repository parent directory fallback.
  final roots = <String>[
    if (baseDir != null && baseDir.isNotEmpty) baseDir,
    exeDir,
    Directory.current.path,
  ];
  final visited = <String>{};
  for (final start in roots) {
    var dir = Directory(start);
    for (var depth = 0; depth < 8; depth++) {
      if (!visited.add(dir.path)) {
        break;
      }
      for (final rel in repoRelPaths) {
        final bytes = await _tryReadFile('${dir.path}$sep$rel');
        if (bytes != null) {
          return bytes;
        }
      }
      final up = dir.parent;
      if (up.path == dir.path) {
        break;
      }
      dir = up;
    }
  }

  // 5. Flutter asset bundle fallback.
  final b = bundle ?? rootBundle;
  for (final key in assetKeys) {
    try {
      final data = await b.load(key);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Object {
      // Try next asset key.
    }
  }
  return null;
}
