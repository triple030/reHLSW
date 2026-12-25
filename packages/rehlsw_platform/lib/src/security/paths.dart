/// File names from foreign data (16 X51).
library;

final RegExp _device = RegExp('^(con|prn|aux|nul|conin\\\$|conout\\\$|com[0-9\u00b9\u00b2\u00b3]|lpt[0-9\u00b9\u00b2\u00b3])\$', caseSensitive: false);

/// A file name Windows keeps for a device (with any extension: aux.txt.yml; spaces before the dot: `con .txt`).
bool isDeviceName(String name) {
  final dot = name.indexOf('.');
  return _device.hasMatch((dot < 0 ? name : name.substring(0, dot)).trimRight());
}
