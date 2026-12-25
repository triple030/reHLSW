/// Unit and loopback tests for UPnP IGD (including strict SSRF rejection) and local firewall diagnosis.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:test/test.dart';

void main() {
  group('UPnP IGD parsers and strict SSRF guard', () {
    test('parses Windows route print and Linux /proc/net/route default gateways', () {
      const winRoute = '''
IPv4 Route Table
===========================================================================
Active Routes:
Network Destination        Netmask          Gateway       Interface  Metric
          0.0.0.0          0.0.0.0      192.168.1.1     192.168.1.50     35
          0.0.0.0          0.0.0.0      10.0.0.1        10.0.0.5         10
        127.0.0.0        255.0.0.0         On-link         127.0.0.1    331
''';
      expect(parseWindowsRouteGateway(winRoute), '10.0.0.1');

      const linuxRoute = '''
Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT
eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0
eth0\t0001A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0
''';
      expect(parseLinuxProcRouteGateway(linuxRoute), '192.168.1.1');
    });

    test('SSRF guard rejects foreign IPs, hostnames, cloud metadata, userinfo, and off-gateway controlURLs', () {
      const gw = '192.168.1.1';
      expect(isAllowedGatewayUrl(Uri.parse('http://192.168.1.1:49000/igddesc.xml'), gw), isTrue);
      expect(isAllowedGatewayUrl(Uri.parse('http://192.168.1.2:49000/igddesc.xml'), gw), isFalse);
      expect(isAllowedGatewayUrl(Uri.parse('http://169.254.169.254/latest/meta-data/'), gw), isFalse);
      expect(isAllowedGatewayUrl(Uri.parse('http://127.0.0.1:8080/admin'), gw), isFalse);
      expect(isAllowedGatewayUrl(Uri.parse('http://router.local:49000/igddesc.xml'), gw), isFalse);
      expect(isAllowedGatewayUrl(Uri.parse('http://user:pass@192.168.1.1:49000/igddesc.xml'), gw), isFalse);
      expect(isAllowedGatewayUrl(Uri.parse('file:///etc/passwd'), gw), isFalse);

      // SSDP LOCATION pointing to another IP is rejected.
      const ssdpEvil = 'HTTP/1.1 200 OK\r\nLOCATION: http://169.254.169.254:80/desc.xml\r\nST: urn:schemas-upnp-org:service:WANIPConnection:1\r\n\r\n';
      expect(parseSsdpLocation(ssdpEvil, gw), isNull);

      const ssdpGood = 'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.1:5000/rootDesc.xml\r\n\r\n';
      expect(parseSsdpLocation(ssdpGood, gw), Uri.parse('http://192.168.1.1:5000/rootDesc.xml'));

      // Malicious XML controlURL pointing to a foreign host is rejected.
      const evilXml = '''
<root><device><serviceList><service>
  <serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
  <controlURL>http://169.254.169.254/ctl/IPConn</controlURL>
</service></serviceList></device></root>
''';
      expect(parseIgdDescription(evilXml, Uri.parse('http://192.168.1.1:5000/rootDesc.xml'), gw), isNull);

      // Malformed controlURL skips the bad service cleanly instead of throwing FormatException.
      const malformedXml = '''
<root><device><serviceList>
  <service>
    <serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
    <controlURL>http://[::1/bad</controlURL>
  </service>
  <service>
    <serviceType>urn:schemas-upnp-org:service:WANPPPConnection:1</serviceType>
    <controlURL>/ctl/PPPConn</controlURL>
  </service>
</serviceList></device></root>
''';
      final parsed = parseIgdDescription(malformedXml, Uri.parse('http://192.168.1.1:5000/rootDesc.xml'), gw);
      expect(parsed, isNotNull);
      expect(parsed!.controlUrl, Uri.parse('http://192.168.1.1:5000/ctl/PPPConn'));
    });

    test('SSDP search drains queued datagrams and swallows SocketException from receive', () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((req) async {
        if (req.uri.path == '/desc.xml') {
          req.response
            ..statusCode = 200
            ..write('''
<root><device><serviceList><service>
  <serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
  <controlURL>/ctl/IPConn</controlURL>
</service></serviceList></device></root>
''');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final errors = <Object>[];
      await runZonedGuarded(() async {
        final fakeSock = _FakeSsdpSocket([
          // Non-gateway datagram queued ahead of valid gateway reply in one read event.
          Datagram(
            Uint8List.fromList(latin1.encode('HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:${srv.port}/evil.xml\r\n\r\n')),
            InternetAddress('192.168.1.99'),
            1900,
          ),
          Datagram(
            Uint8List.fromList(latin1.encode('HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:${srv.port}/desc.xml\r\n\r\n')),
            InternetAddress('127.0.0.1'),
            1900,
          ),
        ], throwAfterDrain: true);
        final client = UpnpIgdClient(
          gatewayResolver: () async => '127.0.0.1',
          bindSsdpSocket: () async => fakeSock,
          ssdpTimeout: const Duration(milliseconds: 50),
        );
        final ep = await client.discover();
        expect(ep, isNotNull);
        expect(ep!.controlUrl, Uri.parse('http://127.0.0.1:${srv.port}/ctl/IPConn'));
      }, (e, _) => errors.add(e));
      expect(errors, isEmpty);
    });

    test('performs discovery, GetExternalIPAddress, AddPortMapping (UDP+TCP), and DeletePortMapping on loopback mock gateway', () async {
      final soapActions = <String>[];
      final soapBodies = <String>[];
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((req) async {
        if (req.uri.path == '/rootDesc.xml') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType('text', 'xml')
            ..write('''
<?xml version="1.0"?>
<root><device><serviceList><service>
  <serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
  <controlURL>/ctl/IPConn</controlURL>
</service></serviceList></device></root>
''');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/ctl/IPConn') {
          final action = req.headers.value('SOAPAction') ?? '';
          final body = await utf8.decoder.bind(req).join();
          soapActions.add(action);
          soapBodies.add(body);
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType('text', 'xml');
          if (action.contains('GetExternalIPAddress')) {
            req.response.write('<s:Envelope><s:Body><u:GetExternalIPAddressResponse><NewExternalIPAddress>198.51.100.77</NewExternalIPAddress></u:GetExternalIPAddressResponse></s:Body></s:Envelope>');
          } else {
            req.response.write('<s:Envelope><s:Body><u:Ok/></s:Body></s:Envelope>');
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      try {
        final client = UpnpIgdClient(
          gatewayResolver: () async => '127.0.0.1',
          ssdpDiscoverer: (_) async => [
            Uri.parse('http://169.254.169.254/evil.xml'), // must be rejected by SSRF guard
            Uri.parse('http://127.0.0.1:${srv.port}/rootDesc.xml'),
          ],
        );
        final ep = await client.discover();
        expect(ep, isNotNull);
        expect(ep!.controlUrl, Uri.parse('http://127.0.0.1:${srv.port}/ctl/IPConn'));
        expect(await client.getExternalIp(ep), '198.51.100.77');

        final mgr = UpnpLeaseManager(client, ep);
        expect(
          await mgr.mapPort(externalPort: 27099, internalPort: 27099, internalClient: '192.168.1.50', protocol: 'UDP'),
          isTrue,
        );
        expect(
          await mgr.mapPort(externalPort: 27100, internalPort: 27100, internalClient: '192.168.1.50', protocol: 'TCP'),
          isTrue,
        );
        expect(mgr.activeMappings.length, 2);
        await mgr.close();
        expect(mgr.activeMappings, isEmpty);

        expect(soapActions.any((a) => a.contains('GetExternalIPAddress')), isTrue);
        expect(soapActions.where((a) => a.contains('AddPortMapping')).length, 2);
        expect(soapActions.where((a) => a.contains('DeletePortMapping')).length, 2);
        expect(soapBodies.any((b) => b.contains('<NewProtocol>UDP</NewProtocol>') && b.contains('<NewExternalPort>27099</NewExternalPort>')), isTrue);
        expect(soapBodies.any((b) => b.contains('<NewProtocol>TCP</NewProtocol>') && b.contains('<NewExternalPort>27100</NewExternalPort>')), isTrue);
      } finally {
        await srv.close(force: true);
      }
    });

    test('deletes mapping immediately if close() runs while addPortMapping is in flight', () async {
      final soapActions = <String>[];
      final soapBodies = <String>[];
      final addStarted = Completer<void>();
      final releaseAdd = Completer<void>();

      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((req) async {
        if (req.uri.path == '/ctl/IPConn') {
          final action = req.headers.value('SOAPAction') ?? '';
          final body = await utf8.decoder.bind(req).join();
          soapActions.add(action);
          soapBodies.add(body);
          if (action.contains('AddPortMapping')) {
            if (!addStarted.isCompleted) addStarted.complete();
            await releaseAdd.future;
            req.response.statusCode = 200;
            req.response.write('<s:Envelope><s:Body><u:Ok/></s:Body></s:Envelope>');
          } else {
            req.response
              ..statusCode = 200
              ..write('<s:Envelope><s:Body><u:Ok/></s:Body></s:Envelope>');
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      try {
        final client = UpnpIgdClient();
        final ep = UpnpServiceEndpoint(
          serviceType: 'urn:schemas-upnp-org:service:WANIPConnection:1',
          controlUrl: Uri.parse('http://127.0.0.1:${srv.port}/ctl/IPConn'),
          gatewayIp: '127.0.0.1',
        );
        final mgr = UpnpLeaseManager(client, ep);

        final mapFuture = mgr.mapPort(
          externalPort: 27099,
          internalPort: 27099,
          internalClient: '192.168.1.50',
          protocol: 'UDP',
        );
        await addStarted.future;
        await mgr.close();
        releaseAdd.complete();

        expect(await mapFuture, isFalse);
        expect(mgr.activeMappings, isEmpty);
        expect(soapActions.where((a) => a.contains('AddPortMapping')).length, 1);
        expect(soapActions.where((a) => a.contains('DeletePortMapping')).length, 1);
        expect(
          soapBodies.last,
          allOf(
            contains('<NewProtocol>UDP</NewProtocol>'),
            contains('<NewExternalPort>27099</NewExternalPort>'),
          ),
        );

        // If addPortMapping failed while closed, no DeletePortMapping is sent.
        soapActions.clear();
        soapBodies.clear();
        final addStarted2 = Completer<void>();
        final releaseAdd2 = Completer<void>();
        final srv2 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        srv2.listen((req) async {
          final action = req.headers.value('SOAPAction') ?? '';
          soapActions.add(action);
          if (action.contains('AddPortMapping')) {
            if (!addStarted2.isCompleted) addStarted2.complete();
            await releaseAdd2.future;
            req.response.statusCode = 500;
          } else {
            req.response.statusCode = 200;
          }
          await req.response.close();
        });
        try {
          final ep2 = UpnpServiceEndpoint(
            serviceType: 'urn:schemas-upnp-org:service:WANIPConnection:1',
            controlUrl: Uri.parse('http://127.0.0.1:${srv2.port}/ctl/IPConn'),
            gatewayIp: '127.0.0.1',
          );
          final mgr2 = UpnpLeaseManager(client, ep2);
          final mapFuture2 = mgr2.mapPort(
            externalPort: 27100,
            internalPort: 27100,
            internalClient: '192.168.1.50',
            protocol: 'TCP',
          );
          await addStarted2.future;
          await mgr2.close();
          releaseAdd2.complete();

          expect(await mapFuture2, isFalse);
          expect(mgr2.activeMappings, isEmpty);
          expect(soapActions.where((a) => a.contains('AddPortMapping')).length, 1);
          expect(soapActions.where((a) => a.contains('DeletePortMapping')), isEmpty);
        } finally {
          await srv2.close(force: true);
        }
      } finally {
        await srv.close(force: true);
      }
    });

    test('renewAll deletes renewed mapping and stops if close() runs mid-renewal', () async {
      final soapActions = <String>[];
      final soapBodies = <String>[];
      var holdNextAdd = false;
      final renewAddStarted = Completer<void>();
      final releaseRenewAdd = Completer<void>();

      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((req) async {
        final action = req.headers.value('SOAPAction') ?? '';
        final body = await utf8.decoder.bind(req).join();
        soapActions.add(action);
        soapBodies.add(body);
        if (action.contains('AddPortMapping') && holdNextAdd) {
          holdNextAdd = false;
          if (!renewAddStarted.isCompleted) renewAddStarted.complete();
          await releaseRenewAdd.future;
        }
        req.response
          ..statusCode = 200
          ..write('<s:Envelope><s:Body><u:Ok/></s:Body></s:Envelope>');
        await req.response.close();
      });

      final client = UpnpIgdClient();
      final ep = UpnpServiceEndpoint(
        serviceType: 'urn:schemas-upnp-org:service:WANIPConnection:1',
        controlUrl: Uri.parse('http://127.0.0.1:${srv.port}/ctl/IPConn'),
        gatewayIp: '127.0.0.1',
      );
      final mgr = UpnpLeaseManager(client, ep);
      expect(await mgr.mapPort(externalPort: 27099, internalPort: 27099, internalClient: '192.168.1.50', protocol: 'UDP'), isTrue);
      expect(await mgr.mapPort(externalPort: 27100, internalPort: 27100, internalClient: '192.168.1.50', protocol: 'TCP'), isTrue);

      soapActions.clear();
      soapBodies.clear();
      holdNextAdd = true;

      final renewFuture = mgr.renewAll();
      await renewAddStarted.future;
      await mgr.close();
      releaseRenewAdd.complete();
      await renewFuture;

      // Only the first mapping's in-flight renewal ran; the second was skipped after _closed.
      expect(soapActions.where((a) => a.contains('AddPortMapping')).length, 1);
      // close() deleted both mappings, then renewAll() deleted the newly re-added 27099/UDP mapping.
      expect(soapActions.where((a) => a.contains('DeletePortMapping')).length, 3);
      expect(
        soapBodies.last,
        allOf(
          contains('<NewProtocol>UDP</NewProtocol>'),
          contains('<NewExternalPort>27099</NewExternalPort>'),
        ),
      );
    });
  });

  group('firewall_check', () {
    test('detects Linux UFW blocked vs open ports and returns exact ufw allow command', () async {
      final blocked = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'linux',
        readFile: (p) async => p == '/etc/ufw/ufw.conf' ? 'ENABLED=yes\n' : null,
        runCommand: (exe, args) async => exe == 'ufw'
            ? const FirewallCommandResult(0, 'Status: active\n\nTo                         Action      From\n22/tcp                     ALLOW       Anywhere\n')
            : null,
      );
      expect(blocked.status, FirewallStatus.blocked);
      expect(blocked.backend, 'ufw');
      expect(blocked.allowCommand, 'sudo ufw allow 27099/udp');

      final open = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'linux',
        readFile: (p) async => p == '/etc/ufw/ufw.conf' ? 'ENABLED=yes\n' : null,
        runCommand: (exe, args) async => exe == 'ufw'
            ? const FirewallCommandResult(0, 'Status: active\n27099/udp                  ALLOW       Anywhere\n')
            : null,
      );
      expect(open.status, FirewallStatus.open);
    });

    test('detects Linux firewalld blocked vs open ports and returns exact firewall-cmd command', () async {
      final blocked = await checkLocalFirewall(
        port: 27100,
        protocol: 'tcp',
        osOverride: 'linux',
        readFile: (_) async => null,
        runCommand: (exe, args) async {
          if (exe == 'firewall-cmd' && args.contains('--state')) return const FirewallCommandResult(0, 'running\n');
          if (exe == 'firewall-cmd' && args.contains('--query-port=27100/tcp')) return const FirewallCommandResult(1, 'no\n');
          return null;
        },
      );
      expect(blocked.status, FirewallStatus.blocked);
      expect(blocked.backend, 'firewalld');
      expect(blocked.allowCommand, 'sudo firewall-cmd --add-port=27100/tcp --permanent && sudo firewall-cmd --reload');

      final open = await checkLocalFirewall(
        port: 27100,
        protocol: 'tcp',
        osOverride: 'linux',
        readFile: (_) async => null,
        runCommand: (exe, args) async {
          if (exe == 'firewall-cmd' && args.contains('--state')) return const FirewallCommandResult(0, 'running\n');
          if (exe == 'firewall-cmd' && args.contains('--query-port=27100/tcp')) return const FirewallCommandResult(0, 'yes\n');
          return null;
        },
      );
      expect(open.status, FirewallStatus.open);
    });

    test('returns exact PowerShell and netsh advfirewall commands on Windows', () async {
      final win = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'windows',
        runCommand: (exe, args) async => const FirewallCommandResult(0, 'Domain Profile Settings:\nState ON\n'),
      );
      expect(win.status, FirewallStatus.blocked);
      expect(win.backend, 'windows_firewall');
      expect(win.allowCommand, contains('New-NetFirewallRule'));
      expect(win.allowCommand, contains('-Protocol UDP -LocalPort 27099'));
      expect(win.alternativeCommand, contains('netsh advfirewall firewall add rule'));
      expect(win.alternativeCommand, contains('protocol=UDP localport=27099'));
    });

    test('detects localized Windows netsh output (DE EIN/AUS, ES Activado) and falls back to Registry EnableFirewall', () async {
      final deOn = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'windows',
        runCommand: (exe, args) async => exe == 'netsh'
            ? const FirewallCommandResult(0, 'Domänenprofileinstellungen:\nStatus                                EIN\n')
            : null,
      );
      expect(deOn.status, FirewallStatus.blocked);

      final deOff = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'windows',
        runCommand: (exe, args) async => exe == 'netsh'
            ? const FirewallCommandResult(0, 'Domänenprofileinstellungen:\nStatus                                AUS\n')
            : null,
      );
      expect(deOff.status, FirewallStatus.inactive);

      final esOn = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'windows',
        runCommand: (exe, args) async => exe == 'netsh'
            ? const FirewallCommandResult(0, 'Configuración de perfil de dominio:\nEstado                                Activado\n')
            : null,
      );
      expect(esOn.status, FirewallStatus.blocked);

      // Unrecognized locale falls back to language-independent Registry EnableFirewall check.
      final regFallback = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'windows',
        runCommand: (exe, args) async {
          if (exe == 'netsh') return const FirewallCommandResult(0, 'CustomLocale:\nFoo  BarBaz\n');
          if (exe == 'reg') {
            return const FirewallCommandResult(
              0,
              'HKEY_LOCAL_MACHINE\\...\\StandardProfile\n    EnableFirewall    REG_DWORD    0x1\n',
            );
          }
          return null;
        },
      );
      expect(regFallback.status, FirewallStatus.blocked);

      // Non-root UFW failure reports unknown rather than falsely claiming blocked.
      final nonRootUfw = await checkLocalFirewall(
        port: 27099,
        protocol: 'udp',
        osOverride: 'linux',
        readFile: (p) async => p == '/etc/ufw/ufw.conf' ? 'ENABLED=yes\n' : null,
        runCommand: (exe, args) async => exe == 'ufw' ? const FirewallCommandResult(1, '', 'ERROR: You need to be root') : null,
      );
      expect(nonRootUfw.status, FirewallStatus.unknown);
    });
  });
}

class _FakeSsdpSocket extends Stream<RawSocketEvent> implements RawDatagramSocket {
  _FakeSsdpSocket(List<Datagram> queued, {this.throwAfterDrain = false}) : _queued = List<Datagram>.from(queued);
  final StreamController<RawSocketEvent> _ctrl = StreamController<RawSocketEvent>();
  final List<Datagram> _queued;
  final bool throwAfterDrain;
  bool _fired = false;
  bool _threw = false;

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _ctrl.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    if (!_fired && !_ctrl.isClosed) {
      _fired = true;
      scheduleMicrotask(() {
        if (!_ctrl.isClosed) _ctrl.add(RawSocketEvent.read);
      });
    }
    return buffer.length;
  }

  @override
  Datagram? receive() {
    if (_queued.isNotEmpty) return _queued.removeAt(0);
    if (throwAfterDrain && !_threw) {
      _threw = true;
      throw const SocketException('ICMP unreachable', osError: OSError('network unreachable', 1232));
    }
    return null;
  }

  @override
  void close() {
    if (!_ctrl.isClosed) unawaited(_ctrl.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
