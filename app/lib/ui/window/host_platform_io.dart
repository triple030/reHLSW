import 'dart:io' show Platform;

/// Host OS checks for native desktop builds and widget tests.
bool get isWindowsHost => Platform.isWindows;
bool get isLinuxHost => Platform.isLinux;
bool get isFlutterTest => Platform.environment.containsKey('FLUTTER_TEST');
