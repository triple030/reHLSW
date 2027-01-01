/// UI-layer host bridge for desktop-only windows, dialogs, RCON widgets, and platform join controller.
library;

export 'host_ui_bridge_io.dart' if (dart.library.js_interop) 'host_ui_bridge_web.dart';
