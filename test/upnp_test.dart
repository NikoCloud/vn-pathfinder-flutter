// #49: the router setup for remote play away from home without Tailscale.
// The UPnP calls run against a fake router on this PC.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/upnp_service.dart';

void main() {
  test('addresses that the internet cannot reach are told apart', () {
    expect(isPrivateIpv4('192.168.1.1'), isTrue);
    expect(isPrivateIpv4('10.0.0.1'), isTrue);
    expect(isPrivateIpv4('172.20.0.1'), isTrue);
    expect(isPrivateIpv4('8.8.8.8'), isFalse);
    expect(isPrivateIpv4('router.example'), isFalse);
    expect(isUnreachablePublicIp('203.0.113.7'), isFalse);
    expect(isUnreachablePublicIp('100.72.1.2'), isTrue, reason: "the provider's shared range");
    expect(isUnreachablePublicIp('192.168.0.5'), isTrue);
    expect(isUnreachablePublicIp(''), isTrue);
  });

  test('forwards, external address and refusals go through the router service', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    var permanentOnly = true;
    server.listen((req) async {
      final action = (req.headers.value('SOAPAction') ?? '').replaceAll('"', '').split('#').last;
      final body = await utf8.decodeStream(req);
      calls.add('$action ${RegExp(r'<NewLeaseDuration>(\d+)<').firstMatch(body)?.group(1) ?? ''}'.trim());
      String ok(String inner) =>
          '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>$inner</s:Body></s:Envelope>';
      if (action == 'GetExternalIPAddress') {
        req.response.write(ok('<u:R><NewExternalIPAddress>203.0.113.7</NewExternalIPAddress></u:R>'));
      } else if (action == 'AddPortMapping' && permanentOnly && !body.contains('<NewLeaseDuration>0<')) {
        req.response.statusCode = 500;
        req.response.write(ok('<s:Fault><detail><UPnPError><errorCode>725</errorCode>'
            '<errorDescription>OnlyPermanentLeasesSupported</errorDescription></UPnPError></detail></s:Fault>'));
      } else if (action == 'DeletePortMapping') {
        req.response.statusCode = 500;
        req.response.write(ok('<s:Fault><detail><UPnPError><errorCode>714</errorCode></UPnPError></detail></s:Fault>'));
      } else {
        req.response.write(ok('<u:R/>'));
      }
      await req.response.close();
    });
    final router = UpnpRouter(
        controlUrl: 'http://127.0.0.1:${server.port}/ctl',
        serviceType: 'urn:schemas-upnp-org:service:WANIPConnection:1',
        name: 'Test');

    expect(await externalIp(router), '203.0.113.7');
    await addMapping(router, port: 8777, protocol: 'TCP', client: '192.168.1.5');
    expect(calls, ['GetExternalIPAddress', 'AddPortMapping 3600', 'AddPortMapping 0'],
        reason: 'a router that only takes lasting forwards gets one');
    permanentOnly = false;
    await deleteMapping(router, port: 8777, protocol: 'TCP'); // already gone: no error
    expect(calls.last, 'DeletePortMapping');
  });
}
