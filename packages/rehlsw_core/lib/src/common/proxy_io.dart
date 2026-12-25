import 'dart:ffi';
import 'dart:io';

import 'proxy.dart';

/// WINHTTP_CURRENT_USER_IE_PROXY_CONFIG: fAutoDetect, lpszAutoConfigUrl, lpszProxy, lpszProxyBypass.
final class _IeProxy extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Uint16> autoConfigUrl;
  external Pointer<Uint16> proxy;
  external Pointer<Uint16> bypass;
}

String? _text(Pointer<Uint16> p) {
  if (p.address == 0) return null;
  final units = <int>[];
  for (var i = 0; i < ProxyRules.maxText + 1 && p[i] != 0; i++) {
    units.add(p[i]);
  }
  return units.length > ProxyRules.maxText ? null : String.fromCharCodes(units);
}

ProxyRules? _once;

/// The proxy of this user, read once (16 X98): the environment first, then on Windows the WinINet setting through
/// WinHttpGetIEProxyConfigForCurrentUser. A PAC script or automatic detection is not followed (direct).
ProxyRules systemProxy() => _once ??= _read();

/// Tests: a fixed proxy, null reads the system again.
set systemProxyForTest(ProxyRules? p) => _once = p;

ProxyRules _read() {
  final env = ProxyRules.fromEnv(Platform.environment);
  if (env != null) return env;
  if (!Platform.isWindows) return ProxyRules.none;
  try {
    final w = DynamicLibrary.open('winhttp.dll');
    final get = w.lookupFunction<Int32 Function(Pointer<_IeProxy>), int Function(Pointer<_IeProxy>)>('WinHttpGetIEProxyConfigForCurrentUser');
    final k = DynamicLibrary.open('kernel32.dll');
    final globalFree = k.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('GlobalFree');
    final alloc = k.lookupFunction<Pointer<Void> Function(Uint32, IntPtr), Pointer<Void> Function(int, int)>('GlobalAlloc');
    final cfg = alloc(0x40, sizeOf<_IeProxy>()).cast<_IeProxy>(); // GPTR: zeroed
    if (cfg.address == 0) return ProxyRules.none;
    try {
      if (get(cfg) == 0) return ProxyRules.none;
      final c = cfg.ref;
      final rules = ProxyRules.fromWinInet(_text(c.proxy), _text(c.bypass));
      for (final p in [c.autoConfigUrl, c.proxy, c.bypass]) {
        if (p.address != 0) globalFree(p.cast());
      }
      return rules;
    } finally {
      globalFree(cfg.cast());
    }
  } on Object {
    return ProxyRules.none;
  }
}
