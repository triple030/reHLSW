/// What a traceroute uses when nothing else is given, on the desktop: the prober of the system and its reverse DNS.
library;

import 'dart:io' show InternetAddress;

import 'traceroute.dart' show NativeTraceProber;
import 'traceroute_models.dart' show TraceProber;

TraceProber defaultTraceProber() => NativeTraceProber();

Future<String?> defaultReverseDns(String ip) async {
  final addr = InternetAddress.tryParse(ip);
  if (addr == null) return null;
  try {
    final rev = await addr.reverse().timeout(const Duration(seconds: 2));
    return rev.host.isEmpty || rev.host == ip ? null : rev.host;
  } on Object {
    return null;
  }
}
