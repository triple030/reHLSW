import 'lang.dart';

/// The tray menu (13 S45c): Open reHLSW, the windows, Exit reHLSW; every label through the translation lookup.
List<Map<String, Object>> trayMenu() {
  Map<String, Object> e(String id, String label, {bool checked = false}) => <String, Object>{'id': id, 'label': tr(label), 'checked': checked};
  const line = <String, Object>{'id': '', 'label': '', 'checked': false};
  return <Map<String, Object>>[
    e('open', 'Open reHLSW'),
    line,
    e('games', 'Games'),
    e('servers', 'Servers'),
    e('settings', 'Settings'),
    line,
    e('exit', 'Exit reHLSW'),
  ];
}
