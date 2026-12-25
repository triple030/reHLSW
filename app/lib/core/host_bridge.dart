/// What only one kind of host has: the desktop with its library, joins by program, rcon and check runs, or the browser
/// with links. The windows import these names from here and ask the `hostHas...` constants what to show.
library;

export 'host_bridge_io.dart' if (dart.library.js_interop) 'host_bridge_web.dart';
export 'host_caps.dart';
