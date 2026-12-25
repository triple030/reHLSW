import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ProtectedStore, joinPasswordKey, rconStoreName;

import '../../core/clipboard.dart';
import '../../core/desktop.dart';
import '../../core/geo_service.dart';
import '../../core/host_caps.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import 'lists_parts.dart' show ListFiles, askReplace, exportFileName, showNote, showSkinDialog;

/// Output formats supported by the customizable export dialog.
enum ExportFormat {
  txt('.txt', 'Plain text (.txt)'),
  csv('.csv', 'CSV (.csv)'),
  json('.json', 'JSON (.json)');

  const ExportFormat(this.extension, this.label);
  final String extension;
  final String label;
}

/// Field selection and format options for server list export.
/// RCON passwords are excluded by default for security.
class ExportOptions {
  const ExportOptions({
    this.includeAddress = true,
    this.includeName = true,
    this.includeGame = true,
    this.includeLocation = true,
    this.includePassword = false,
    this.includeRconPassword = false,
    this.format = ExportFormat.txt,
  });

  final bool includeAddress;
  final bool includeName;
  final bool includeGame;
  final bool includeLocation;
  final bool includePassword;
  final bool includeRconPassword;
  final ExportFormat format;

  bool get hasAnyField =>
      includeAddress || includeName || includeGame || includeLocation || includePassword || includeRconPassword;

  ExportOptions copyWith({
    bool? includeAddress,
    bool? includeName,
    bool? includeGame,
    bool? includeLocation,
    bool? includePassword,
    bool? includeRconPassword,
    ExportFormat? format,
  }) => ExportOptions(
    includeAddress: includeAddress ?? this.includeAddress,
    includeName: includeName ?? this.includeName,
    includeGame: includeGame ?? this.includeGame,
    includeLocation: includeLocation ?? this.includeLocation,
    includePassword: includePassword ?? this.includePassword,
    includeRconPassword: includeRconPassword ?? this.includeRconPassword,
    format: format ?? this.format,
  );
}

/// One normalized server record ready for customizable export.
class ExportRowData {
  const ExportRowData({
    required this.address,
    this.name = '',
    this.game = '',
    this.country = '',
    this.location = '',
    this.password = '',
    this.rconPassword = '',
  });

  final String address;
  final String name;
  final String game;
  final String country;
  final String location;
  final String password;
  final String rconPassword;

  String get countryAndLocation {
    if (country.isNotEmpty && location.isNotEmpty) {
      return '$country ($location)';
    }
    return country.isNotEmpty ? country : location;
  }
}

/// Formats [rows] according to [options] (`.txt`, `.csv`, or `.json`).
/// Password and RCON password fields are strictly omitted unless explicitly enabled in [options].
String formatCustomExport({
  required List<ExportRowData> rows,
  required ExportOptions options,
}) {
  switch (options.format) {
    case ExportFormat.json:
      final list = <Map<String, String>>[
        for (final r in rows)
          <String, String>{
            if (options.includeAddress) 'address': r.address,
            if (options.includeName) 'name': r.name,
            if (options.includeGame) 'game': r.game,
            if (options.includeLocation) 'country': r.country,
            if (options.includeLocation) 'location': r.location,
            if (options.includePassword) 'password': r.password,
            if (options.includeRconPassword) 'rconPassword': r.rconPassword,
          },
      ];
      return const JsonEncoder.withIndent('  ').convert(list);
    case ExportFormat.csv:
      String esc(String s) {
        var clean = s.replaceAll('\r', '').replaceAll('\n', ' ');
        // Neutralize spreadsheet formula injection (=, +, -, @, leading tab).
        if (clean.isNotEmpty) {
          final first = clean.codeUnitAt(0);
          if (first == 0x3D || first == 0x2B || first == 0x2D || first == 0x40 || first == 0x09) {
            clean = "'$clean";
          }
        }
        if (clean.contains(',') || clean.contains(';') || clean.contains('"')) {
          return '"${clean.replaceAll('"', '""')}"';
        }
        return clean;
      }
      final headers = <String>[
        if (options.includeAddress) 'IP:Port',
        if (options.includeName) 'Name',
        if (options.includeGame) 'Game',
        if (options.includeLocation) 'Country',
        if (options.includeLocation) 'Location',
        if (options.includePassword) 'Password',
        if (options.includeRconPassword) 'RCON Password',
      ];
      final sb = StringBuffer()..writeln(headers.join(','));
      for (final r in rows) {
        final cols = <String>[
          if (options.includeAddress) esc(r.address),
          if (options.includeName) esc(r.name),
          if (options.includeGame) esc(r.game),
          if (options.includeLocation) esc(r.country),
          if (options.includeLocation) esc(r.location),
          if (options.includePassword) esc(r.password),
          if (options.includeRconPassword) esc(r.rconPassword),
        ];
        sb.writeln(cols.join(','));
      }
      return sb.toString();
    case ExportFormat.txt:
      final sb = StringBuffer();
      for (final r in rows) {
        final parts = <String>[
          if (options.includeAddress) r.address,
          if (options.includeName && r.name.isNotEmpty) r.name,
          if (options.includeGame && r.game.isNotEmpty) r.game,
          if (options.includeLocation && r.countryAndLocation.isNotEmpty) r.countryAndLocation,
          if (options.includePassword && r.password.isNotEmpty) 'pw=${r.password}',
          if (options.includeRconPassword && r.rconPassword.isNotEmpty) 'rcon=${r.rconPassword}',
        ];
        sb.writeln(parts.join('\t'));
      }
      return sb.toString();
  }
}

/// Builds [ExportRowData] entries from [rows], resolving saved join/RCON credentials only when requested.
List<ExportRowData> buildExportRows(
  ServersModel model,
  List<ListRow> rows, {
  ProtectedStore? store,
  GeoService? geo,
  bool resolvePasswords = false,
  bool resolveRconPasswords = false,
}) {
  final service = geo ?? GeoService.instance;
  return <ExportRowData>[
    for (final r in rows)
      () {
        final loc = service.lookup(r.rec.host);
        final country = model.countryCellOf(r).isNotEmpty
            ? model.countryCellOf(r)
            : (loc?.countryName ?? '');
        final location = r.row.isWardogsRow
            ? r.row.effectiveWardogsRegion
            : (r.row.effectiveGeoRegion.isNotEmpty
                  ? r.row.effectiveGeoRegion
                  : (loc?.regionLabel ?? ''));
        final joinPw = resolvePasswords && store != null
            ? (store.read(joinPasswordKey(r.rec.host, r.rec.port)) ?? '')
            : '';
        final rconPw = resolveRconPasswords && store != null
            ? (store.read(rconStoreName(r.rec.host, r.rec.port)) ?? '')
            : '';
        return ExportRowData(
          address: r.address,
          name: plainText(r.rec.name),
          game: model.gameCellOf(r),
          country: country,
          location: location,
          password: joinPw,
          rconPassword: rconPw,
        );
      }(),
  ];
}

String _withExtension(String path, String ext) {
  final t = path.trim();
  if (t.isEmpty) {
    return t;
  }
  final lower = t.toLowerCase();
  for (final known in const <String>['.txt', '.csv', '.json']) {
    if (lower.endsWith(known)) {
      return '${t.substring(0, t.length - known.length)}$ext';
    }
  }
  return '$t$ext';
}

/// Opens the customizable server list export dialog with field checkboxes, RCON warning, and format picker.
void showExportDialog(
  BuildContext context, {
  required ServersModel model,
  required String listName,
  List<ListRow>? rows,
  ListFiles? files,
  ProtectedStore? store,
  GeoService? geo,
  void Function(String note)? onDone,
}) {
  final sourceRows = rows ?? model.view;
  final baseName = exportFileName(listName);
  final sep = !kIsWeb && (files != null && files.folder.contains(r'\') || defaultTargetPlatform == TargetPlatform.windows)
      ? r'\'
      : '/';
  final pathCtl = TextEditingController(
    text: files == null || files.folder.isEmpty ? baseName : '${files.folder}$sep$baseName',
  );
  var options = const ExportOptions();
  var disposed = false;

  String renderText() => formatCustomExport(
    rows: buildExportRows(
      model,
      sourceRows,
      store: store,
      geo: geo,
      resolvePasswords: options.includePassword,
      resolveRconPasswords: options.includeRconPassword,
    ),
    options: options,
  );

  showSkinDialog(
    context,
    title: 'Export "$listName"',
    width: 460,
    dismissOnScrim: false,
    submit: (close) {
      if (!options.hasAnyField) {
        showNote(context, 'Export', 'Select at least one field to export.');
        return;
      }
      final p = pathCtl.text.trim();
      final text = renderText();
      close();
      void save() {
        final err = files == null ? 'No folder for files.' : files.write(p, text);
        final msg = err ?? 'Exported ${sourceRows.length} servers.';
        model.note = msg;
        model.touched();
        if (onDone != null) {
          onDone(msg);
        } else if (err != null) {
          showNote(context, 'Export', err);
        }
      }

      askReplace(context, files, p, save);
    },
    actions: <String, void Function(VoidCallback close)>{
      'Copy': (close) {
        if (!options.hasAnyField) {
          showNote(context, 'Export', 'Select at least one field to export.');
          return;
        }
        final text = renderText();
        close();
        unawaited(
          copyText(text).then((copied) {
            if (!copied) {
              return;
            }
            const msg = 'Export copied to clipboard.';
            model.note = msg;
            model.touched();
            onDone?.call(msg);
          }),
        );
      },
    },
    onClosed: () {
      disposed = true;
      pathCtl.dispose();
    },
    body: (ctx, close) {
      final c = RehlswTheme.of(ctx);
      final m = RehlswTheme.metricsOf(ctx);
      final t = RehlswTheme.textOf(ctx);
      return StatefulBuilder(
        builder: (ctx, set) {
          void setOpt(ExportOptions next) {
            set(() {
              final fmtChanged = next.format != options.format;
              options = next;
              if (fmtChanged) {
                pathCtl.text = _withExtension(pathCtl.text, next.format.extension);
              }
            });
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Label(
                '${sourceRows.length} ${sourceRows.length == 1 ? 'server' : 'servers'} ready for export.',
                style: t.secondary,
                color: c.textSecondary,
              ),
              SizedBox(height: m.px(8)),
              Label('Fields', style: t.bodyBold, color: c.text),
              SizedBox(height: m.px(4)),
              CheckLabel(
                'IP:Port',
                key: const ValueKey<String>('export:field:address'),
                checked: options.includeAddress,
                onChanged: (v) => setOpt(options.copyWith(includeAddress: v)),
              ),
              CheckLabel(
                'Server name',
                key: const ValueKey<String>('export:field:name'),
                checked: options.includeName,
                onChanged: (v) => setOpt(options.copyWith(includeName: v)),
              ),
              CheckLabel(
                'Game',
                key: const ValueKey<String>('export:field:game'),
                checked: options.includeGame,
                onChanged: (v) => setOpt(options.copyWith(includeGame: v)),
              ),
              CheckLabel(
                'Country / Location',
                key: const ValueKey<String>('export:field:location'),
                checked: options.includeLocation,
                onChanged: (v) => setOpt(options.copyWith(includeLocation: v)),
              ),
              // a page keeps no passwords
              if (hostHasRcon) ...<Widget>[
                CheckLabel(
                  'Server password',
                  key: const ValueKey<String>('export:field:password'),
                  checked: options.includePassword,
                  onChanged: (v) => setOpt(options.copyWith(includePassword: v)),
                ),
                CheckLabel(
                  'RCON password',
                  key: const ValueKey<String>('export:field:rconPassword'),
                  checked: options.includeRconPassword,
                  onChanged: (v) => setOpt(options.copyWith(includeRconPassword: v)),
                ),
                Padding(
                  padding: EdgeInsets.only(left: m.px(20), top: m.px(2)),
                  child: Label(
                    options.includeRconPassword
                        ? 'Warning: exported output will contain plaintext RCON passwords.'
                        : 'RCON passwords are excluded by default for security.',
                    key: const ValueKey<String>('export:rcon-note'),
                    style: t.secondary,
                    color: options.includeRconPassword ? c.danger : c.textMuted,
                  ),
                ),
              ],
              SizedBox(height: m.px(10)),
              Label('Format', style: t.bodyBold, color: c.text),
              SizedBox(height: m.px(4)),
              SegmentedBar<ExportFormat>(
                key: const ValueKey<String>('export:format'),
                items: const <(ExportFormat, String)>[
                  (ExportFormat.txt, '.txt'),
                  (ExportFormat.csv, '.csv'),
                  (ExportFormat.json, '.json'),
                ],
                selected: options.format,
                onChanged: (f) => setOpt(options.copyWith(format: f)),
              ),
              SizedBox(height: m.px(10)),
              Label('File', style: t.bodyBold, color: c.text),
              SizedBox(height: m.px(4)),
              Row(
                children: <Widget>[
                  Expanded(
                    child: SkinField(
                      key: const ValueKey<String>('export:path'),
                      controller: pathCtl,
                      maxLength: 512,
                    ),
                  ),
                  // a download has no folder to choose
                  if (!kIsWeb) ...<Widget>[
                    SizedBox(width: m.px(6)),
                    SkinButton(
                      key: const ValueKey<String>('export:browse'),
                      label: 'Browse...',
                      onTap: () => unawaited(() async {
                        final picked = await DesktopPlatform.current.pickSaveFile(
                          'Export "$listName"',
                          folder: files?.folder ?? '',
                          defaultName: _withExtension(baseName, options.format.extension),
                        );
                        if (!disposed && picked != null && picked.isNotEmpty) {
                          set(() => pathCtl.text = picked);
                        }
                      }()),
                    ),
                  ],
                ],
              ),
            ],
          );
        },
      );
    },
    buttons: const <(String, bool, VoidCallback?)>[
      ('Cancel', false, null),
      ('Copy', false, null),
      ('Export', true, null),
    ],
  );
}
