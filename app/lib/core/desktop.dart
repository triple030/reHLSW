/// The desktop seam with the parts of this host: Win32 and Linux on the desktop, the browser on the web.
library;

export 'desktop_io.dart' if (dart.library.js_interop) 'desktop_web.dart';
export 'desktop_platform.dart';
