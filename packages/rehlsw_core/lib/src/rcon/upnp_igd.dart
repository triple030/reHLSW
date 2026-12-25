/// Clean-room opt-in UPnP IGD port mapper (UDP and TCP) with strict gateway-only SSRF protection.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../common/ip.dart';
import '../common/system_tool_io.dart';

const int _upnpMaxXmlBytes = 256 * 1024;
const int _upnpMaxSoapBytes = 64 * 1024;
const Duration _upnpHttpTimeout = Duration(seconds: 3);

const List<String> _ssdpTargets = [
  'urn:schemas-upnp-org:service:WANIPConnection:1',
  'urn:schemas-upnp-org:service:WANPPPConnection:1',
  'urn:schemas-upnp-org:device:InternetGatewayDevice:1',
];

/// Parses the IPv4 default gateway from Windows `route print 0.0.0.0` output (picks lowest metric).
String? parseWindowsRouteGateway(String output) {
  String? bestIp;
  var bestMetric = 1 << 30;
  final rx = RegExp(r'^\s*0\.0\.0\.0\s+0\.0\.0\.0\s+(\d{1,3}(?:\.\d{1,3}){3})\s+\d{1,3}(?:\.\d{1,3}){3}\s+(\d+)\s*$');
  for (final raw in output.split('\n')) {
    final m = rx.firstMatch(raw.trimRight());
    if (m == null) continue;
    final gw = m.group(1)!;
    final metric = int.tryParse(m.group(2)!) ?? (1 << 29);
    if (parseIPv4(gw) != null && gw != '0.0.0.0' && metric < bestMetric) {
      bestMetric = metric;
      bestIp = gw;
    }
  }
  return bestIp;
}

/// Parses the IPv4 default gateway from Linux `/proc/net/route`.
String? parseLinuxProcRouteGateway(String content) {
  String? bestIp;
  var bestMetric = 1 << 30;
  for (final raw in content.split('\n').skip(1)) {
    final cols = raw.trim().split(RegExp(r'\s+'));
    if (cols.length < 8) continue;
    if (cols[1] != '00000000') continue;
    final flags = int.tryParse(cols[3], radix: 16) ?? 0;
    if ((flags & 0x2) == 0) continue; // RTF_GATEWAY
    final gwHex = cols[2];
    if (gwHex.length != 8) continue;
    final gwNum = int.tryParse(gwHex, radix: 16);
    if (gwNum == null || gwNum == 0) continue;
    // /proc/net/route stores IPv4 addresses in host byte order (little-endian on x86/ARM).
    final ip = '${gwNum & 0xFF}.${(gwNum >> 8) & 0xFF}.${(gwNum >> 16) & 0xFF}.${(gwNum >> 24) & 0xFF}';
    final metric = int.tryParse(cols[6]) ?? (1 << 29);
    if (parseIPv4(ip) != null && metric < bestMetric) {
      bestMetric = metric;
      bestIp = ip;
    }
  }
  return bestIp;
}

/// Detects the local IPv4 default gateway on Windows or Linux.
Future<String?> detectDefaultGateway() async {
  try {
    if (Platform.isWindows) {
      final proc = await Process.start(windowsTool('ROUTE.EXE'), const ['print', '0.0.0.0']);
      final outBuf = StringBuffer();
      final outSub = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(
        (chunk) {
          if (outBuf.length < 64 * 1024) outBuf.write(chunk);
        },
        onError: (Object _) {},
      );
      final errSub = proc.stderr.listen((_) {}, onError: (Object _) {});
      var timedOut = false;
      final timer = Timer(const Duration(seconds: 3), () {
        timedOut = true;
        try {
          proc.kill();
        } on Object {
          // ignore
        }
      });
      try {
        final code = await proc.exitCode;
        await outSub.asFuture<void>().timeout(const Duration(milliseconds: 200), onTimeout: () {});
        if (!timedOut && code == 0) {
          return parseWindowsRouteGateway(outBuf.toString());
        }
      } finally {
        timer.cancel();
        await outSub.cancel();
        await errSub.cancel();
      }
      return null;
    }
    if (Platform.isLinux) {
      final f = File('/proc/net/route');
      if (await f.exists()) {
        return parseLinuxProcRouteGateway(await f.readAsString());
      }
    }
  } on Object {
    return null;
  }
  return null;
}

/// SSRF guard: returns true ONLY when [uri] uses http(s), has a valid port, and its host is the exact IPv4 [gatewayIp].
bool isAllowedGatewayUrl(Uri uri, String gatewayIp) {
  final gw = gatewayIp.trim();
  if (parseIPv4(gw) == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  if (uri.host != gw) return false;
  final p = uri.hasPort ? uri.port : (scheme == 'https' ? 443 : 80);
  return p >= 1 && p <= 65535;
}

/// Extracts `LOCATION:` URI from an SSDP `M-SEARCH` response if and only if its host matches [gatewayIp].
Uri? parseSsdpLocation(String response, String gatewayIp) {
  for (final raw in response.split('\n')) {
    final line = raw.trim();
    if (line.toLowerCase().startsWith('location:')) {
      final val = line.substring(9).trim();
      final uri = Uri.tryParse(val);
      if (uri != null && isAllowedGatewayUrl(uri, gatewayIp)) return uri;
      return null;
    }
  }
  return null;
}

/// Discovered UPnP IGD control endpoint on the local gateway.
class UpnpServiceEndpoint {
  const UpnpServiceEndpoint({
    required this.gatewayIp,
    required this.serviceType,
    required this.controlUrl,
  });

  final String gatewayIp;
  final String serviceType;
  final Uri controlUrl;
}

final RegExp _serviceBlockRx = RegExp(r'<service\b[^>]*>(.*?)</service>', caseSensitive: false, dotAll: true);
final RegExp _serviceTypeRx = RegExp(r'<serviceType>\s*([^<]+?)\s*</serviceType>', caseSensitive: false);
final RegExp _controlUrlRx = RegExp(r'<controlURL>\s*([^<]+?)\s*</controlURL>', caseSensitive: false);

/// Parses a UPnP IGD XML description and returns a gateway-validated WANIPConnection/WANPPPConnection endpoint.
UpnpServiceEndpoint? parseIgdDescription(String xml, Uri descriptionUrl, String gatewayIp) {
  if (xml.length > _upnpMaxXmlBytes) return null;
  if (!isAllowedGatewayUrl(descriptionUrl, gatewayIp)) return null;
  for (final match in _serviceBlockRx.allMatches(xml)) {
    final block = match.group(1)!;
    final st = _serviceTypeRx.firstMatch(block)?.group(1)?.trim() ?? '';
    final low = st.toLowerCase();
    final isWan = low.contains('wanipconnection:1') ||
        low.contains('wanipconnection:2') ||
        low.contains('wanpppconnection:1');
    if (!isWan) continue;
    final ctrlRaw = _controlUrlRx.firstMatch(block)?.group(1)?.trim() ?? '';
    if (ctrlRaw.isEmpty) continue;
    final Uri resolved;
    try {
      resolved = descriptionUrl.resolve(ctrlRaw);
    } on FormatException {
      continue;
    }
    if (!isAllowedGatewayUrl(resolved, gatewayIp)) continue;
    return UpnpServiceEndpoint(gatewayIp: gatewayIp, serviceType: st, controlUrl: resolved);
  }
  return null;
}

String _xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// One active UPnP port mapping entry.
class UpnpPortMapping {
  const UpnpPortMapping({
    required this.externalPort,
    required this.internalPort,
    required this.internalClient,
    required this.protocol,
    required this.description,
    required this.leaseSeconds,
  });

  final int externalPort;
  final int internalPort;
  final String internalClient;
  final String protocol; // 'UDP' or 'TCP'
  final String description;
  final int leaseSeconds;
}

/// Pure-Dart UPnP IGD client with strict gateway-only SSRF enforcement.
class UpnpIgdClient {
  UpnpIgdClient({
    Future<String?> Function()? gatewayResolver,
    Future<List<Uri>> Function(String gatewayIp)? ssdpDiscoverer,
    Future<RawDatagramSocket> Function()? bindSsdpSocket,
    Duration httpTimeout = _upnpHttpTimeout,
    Duration ssdpTimeout = const Duration(milliseconds: 1200),
  })  : _gatewayResolver = gatewayResolver ?? detectDefaultGateway,
        _ssdpDiscoverer = ssdpDiscoverer,
        _bindSsdpSocket = bindSsdpSocket,
        _httpTimeout = httpTimeout,
        _ssdpTimeout = ssdpTimeout;

  final Future<String?> Function() _gatewayResolver;
  final Future<List<Uri>> Function(String gatewayIp)? _ssdpDiscoverer;
  final Future<RawDatagramSocket> Function()? _bindSsdpSocket;
  final Duration _httpTimeout;
  final Duration _ssdpTimeout;

  /// Discovers a UPnP IGD service exclusively on the local default gateway.
  /// Probes SSDP first, then FRITZ!Box (`:49000/igddesc.xml`) and miniupnpd (`:5000/rootDesc.xml`) fallbacks.
  Future<UpnpServiceEndpoint?> discover({List<Uri>? extraFallbackUrls}) async {
    final gw = await _gatewayResolver();
    if (gw == null || parseIPv4(gw) == null) return null;

    final candidates = <Uri>[];
    final seen = <String>{};
    void addCandidate(Uri u) {
      if (isAllowedGatewayUrl(u, gw) && seen.add(u.toString())) {
        candidates.add(u);
      }
    }

    final discovered = await (_ssdpDiscoverer != null ? _ssdpDiscoverer(gw) : _sendSsdpSearch(gw));
    for (final u in discovered) {
      addCandidate(u);
    }
    if (extraFallbackUrls != null) {
      for (final u in extraFallbackUrls) {
        addCandidate(u);
      }
    }
    addCandidate(Uri.parse('http://$gw:49000/igddesc.xml'));
    addCandidate(Uri.parse('http://$gw:5000/rootDesc.xml'));

    for (final url in candidates) {
      final xml = await _httpGet(url, gw);
      if (xml == null) continue;
      final ep = parseIgdDescription(xml, url, gw);
      if (ep != null) return ep;
    }
    return null;
  }

  Future<List<Uri>> _sendSsdpSearch(String gatewayIp) async {
    final results = <Uri>[];
    RawDatagramSocket? sock;
    StreamSubscription<RawSocketEvent>? sub;
    try {
      sock = await (_bindSsdpSocket != null
          ? _bindSsdpSocket()
          : RawDatagramSocket.bind(InternetAddress.anyIPv4, 0));
      final multicast = InternetAddress('239.255.255.250');
      sub = sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        for (var n = 0; n < 64; n++) {
          final Datagram? d;
          try {
            d = sock?.receive();
          } on SocketException {
            break;
          }
          if (d == null) break;
          // Strict source check: ignore SSDP replies from hosts other than the default gateway.
          if (d.address.address != gatewayIp) continue;
          final loc = parseSsdpLocation(latin1.decode(d.data), gatewayIp);
          if (loc != null) results.add(loc);
        }
      }, onError: (Object _) {});
      for (final st in _ssdpTargets) {
        final msg = 'M-SEARCH * HTTP/1.1\r\n'
            'HOST: 239.255.255.250:1900\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 1\r\n'
            'ST: $st\r\n\r\n';
        sock.send(ascii.encode(msg), multicast, 1900);
      }
      await Future<void>.delayed(_ssdpTimeout);
    } on Object {
      // SSDP unavailable or blocked; fallbacks will still be checked.
    } finally {
      try {
        await sub?.cancel();
      } on Object {
        // ignore cancellation errors
      }
      sock?.close();
    }
    return results;
  }

  /// Queries the gateway's external IPv4 address via SOAP `GetExternalIPAddress`.
  Future<String?> getExternalIp(UpnpServiceEndpoint ep) async {
    final body = await _soapCall(ep, 'GetExternalIPAddress', '');
    if (body == null) return null;
    final m = RegExp(r'<NewExternalIPAddress>\s*([^<]+?)\s*</NewExternalIPAddress>', caseSensitive: false).firstMatch(body);
    final ip = m?.group(1)?.trim() ?? '';
    return parseIPv4(ip) != null ? ip : null;
  }

  /// Adds a UDP or TCP port mapping via SOAP `AddPortMapping`.
  Future<bool> addPortMapping(UpnpServiceEndpoint ep, UpnpPortMapping mapping) async {
    final proto = mapping.protocol.trim().toUpperCase();
    if (proto != 'UDP' && proto != 'TCP') return false;
    if (mapping.externalPort < 1 || mapping.externalPort > 65535) return false;
    if (mapping.internalPort < 1 || mapping.internalPort > 65535) return false;
    if (parseIPv4(mapping.internalClient) == null) return false;
    final lease = mapping.leaseSeconds < 0 ? 0 : mapping.leaseSeconds;
    final args = '<NewRemoteHost></NewRemoteHost>'
        '<NewExternalPort>${mapping.externalPort}</NewExternalPort>'
        '<NewProtocol>$proto</NewProtocol>'
        '<NewInternalPort>${mapping.internalPort}</NewInternalPort>'
        '<NewInternalClient>${_xmlEscape(mapping.internalClient)}</NewInternalClient>'
        '<NewEnabled>1</NewEnabled>'
        '<NewPortMappingDescription>${_xmlEscape(mapping.description)}</NewPortMappingDescription>'
        '<NewLeaseDuration>$lease</NewLeaseDuration>';
    final res = await _soapCall(ep, 'AddPortMapping', args);
    return res != null;
  }

  /// Removes a UDP or TCP port mapping via SOAP `DeletePortMapping`.
  Future<bool> deletePortMapping(UpnpServiceEndpoint ep, {required int externalPort, required String protocol}) async {
    final proto = protocol.trim().toUpperCase();
    if (proto != 'UDP' && proto != 'TCP') return false;
    if (externalPort < 1 || externalPort > 65535) return false;
    final args = '<NewRemoteHost></NewRemoteHost>'
        '<NewExternalPort>$externalPort</NewExternalPort>'
        '<NewProtocol>$proto</NewProtocol>';
    final res = await _soapCall(ep, 'DeletePortMapping', args);
    return res != null;
  }

  Future<String?> _httpGet(Uri url, String gatewayIp) async {
    if (!isAllowedGatewayUrl(url, gatewayIp)) return null;
    // Gateway discovery must connect directly to the LAN router, never via an environment HTTP proxy.
    final client = HttpClient()
      ..connectionTimeout = _httpTimeout
      ..findProxy = (_) => 'DIRECT';
    try {
      final req = await client.getUrl(url).timeout(_httpTimeout);
      req.followRedirects = false;
      final res = await req.close().timeout(_httpTimeout);
      if (res.statusCode != 200) return null;
      return await _readBoundedText(res, _upnpMaxXmlBytes);
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _soapCall(UpnpServiceEndpoint ep, String action, String argsXml) async {
    if (!isAllowedGatewayUrl(ep.controlUrl, ep.gatewayIp)) return null;
    final envelope = '<?xml version="1.0"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:$action xmlns:u="${_xmlEscape(ep.serviceType)}">$argsXml</u:$action></s:Body>'
        '</s:Envelope>';
    final payload = utf8.encode(envelope);
    // Gateway SOAP requests must connect directly to the LAN router, never via an environment HTTP proxy.
    final client = HttpClient()
      ..connectionTimeout = _httpTimeout
      ..findProxy = (_) => 'DIRECT';
    try {
      final req = await client.postUrl(ep.controlUrl).timeout(_httpTimeout);
      req.followRedirects = false;
      req.headers.set('Content-Type', 'text/xml; charset="utf-8"');
      req.headers.set('SOAPAction', '"${ep.serviceType}#$action"');
      req.headers.contentLength = payload.length;
      req.add(payload);
      final res = await req.close().timeout(_httpTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      return await _readBoundedText(res, _upnpMaxSoapBytes);
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _readBoundedText(HttpClientResponse res, int limit) async {
    final out = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in res.timeout(_httpTimeout)) {
      total += chunk.length;
      if (total > limit) return null;
      out.add(chunk);
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  }
}

/// Manages active UPnP port mappings with periodic lease renewal and clean teardown.
class UpnpLeaseManager {
  UpnpLeaseManager(this.client, this.endpoint);

  final UpnpIgdClient client;
  final UpnpServiceEndpoint endpoint;
  final List<UpnpPortMapping> _active = [];
  Timer? _renewTimer;
  bool _closed = false;

  List<UpnpPortMapping> get activeMappings => List.unmodifiable(_active);

  /// Opens a mapping and schedules automatic renewal before the lease expires.
  Future<bool> mapPort({
    required int externalPort,
    required int internalPort,
    required String internalClient,
    required String protocol,
    String description = 'reHLSW Live Log',
    int leaseSeconds = 3600,
  }) async {
    if (_closed) return false;
    final m = UpnpPortMapping(
      externalPort: externalPort,
      internalPort: internalPort,
      internalClient: internalClient,
      protocol: protocol.toUpperCase(),
      description: description,
      leaseSeconds: leaseSeconds,
    );
    final ok = await client.addPortMapping(endpoint, m);
    if (_closed) {
      if (ok) {
        await client.deletePortMapping(
          endpoint,
          externalPort: m.externalPort,
          protocol: m.protocol,
        );
      }
      return false;
    }
    if (!ok) return false;
    _active.removeWhere((x) => x.externalPort == m.externalPort && x.protocol == m.protocol);
    _active.add(m);
    _scheduleRenewal();
    return true;
  }

  void _scheduleRenewal() {
    _renewTimer?.cancel();
    if (_closed || _active.isEmpty) return;
    var minLease = 3600;
    for (final m in _active) {
      if (m.leaseSeconds > 0 && m.leaseSeconds < minLease) minLease = m.leaseSeconds;
    }
    final intervalSec = (minLease ~/ 2).clamp(60, 1800);
    _renewTimer = Timer.periodic(Duration(seconds: intervalSec), (_) {
      unawaited(renewAll());
    });
  }

  Future<void> renewAll() async {
    for (final m in _active.toList()) {
      if (_closed) break;
      final ok = await client.addPortMapping(endpoint, m);
      if (_closed) {
        if (ok) {
          await client.deletePortMapping(
            endpoint,
            externalPort: m.externalPort,
            protocol: m.protocol,
          );
        }
        break;
      }
    }
  }

  /// Cancels renewal timers and deletes all registered mappings from the gateway.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _renewTimer?.cancel();
    _renewTimer = null;
    for (final m in _active.toList()) {
      await client.deletePortMapping(endpoint, externalPort: m.externalPort, protocol: m.protocol);
    }
    _active.clear();
  }
}
