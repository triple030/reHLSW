import 'package:flutter/widgets.dart';

/// Responsive viewport classes for Web Lite.
enum WebViewport { mobile, tablet, desktop }

/// Width thresholds for responsive Web Lite shells.
abstract final class WebBreakpoints {
  /// Widths strictly below this use the mobile shell.
  static const double mobileMax = 680;

  /// Widths from [mobileMax] up to strictly below this use the tablet shell.
  static const double tabletMax = 1024;

  static WebViewport ofWidth(double w) {
    if (w < mobileMax) {
      return WebViewport.mobile;
    }
    if (w < tabletMax) {
      return WebViewport.tablet;
    }
    return WebViewport.desktop;
  }
}

/// Exposes the active responsive Web Lite viewport to descendants.
class WebLayoutScope extends InheritedWidget {
  const WebLayoutScope({super.key, required this.viewport, required super.child});

  final WebViewport viewport;

  bool get isMobile => viewport == WebViewport.mobile;
  bool get isTablet => viewport == WebViewport.tablet;
  bool get isCompact => viewport != WebViewport.desktop;

  static WebLayoutScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WebLayoutScope>();

  /// Reads the enclosing [WebLayoutScope] without registering a rebuild dependency.
  static WebLayoutScope? peekOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WebLayoutScope>();

  static WebLayoutScope of(BuildContext context) => maybeOf(context)!;

  @override
  bool updateShouldNotify(WebLayoutScope oldWidget) => viewport != oldWidget.viewport;
}
