import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

/// Asks the home router to forward a port to this PC (UPnP Internet Gateway
/// Device), for remote play away from home without Tailscale (#49). Plain
/// Dart over the local network, the same on every system. Nothing here talks
/// to anything but the router.

/// A router that answered, and the service that forwards ports.
class UpnpRouter {
  final String controlUrl;
  final String serviceType;
  final String name;
  const UpnpRouter({required this.controlUrl, required this.serviceType, required this.name});
}

class UpnpError implements Exception {
  final String message;
  const UpnpError(this.message);
  @override
  String toString() => message;
}

const _wanServices = [
  'urn:schemas-upnp-org:service:WANIPConnection:2',
  'urn:schemas-upnp-org:service:WANIPConnection:1',
  'urn:schemas-upnp-org:service:WANPPPConnection:1',
];

/// Whether [ip] is a private (home network) IPv4 address.
bool isPrivateIpv4(String ip) {
  final o = ip.split('.').map(int.tryParse).toList();
  if (o.length != 4 || o.any((x) => x == null || x < 0 || x > 255)) return false;
  final a = o[0]!, b = o[1]!;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) || (a == 169 && b == 254);
}

/// Whether the router's own internet address can't be reached from outside:
/// a private or carrier-shared (100.64.0.0/10) address means the provider
/// puts another router in front of yours, and forwarding a port on yours
/// opens nothing.
bool isUnreachablePublicIp(String ip) {
  final o = ip.split('.').map(int.tryParse).toList();
  if (o.length != 4 || o.any((x) => x == null)) return true;
  return isPrivateIpv4(ip) || (o[0] == 100 && o[1]! >= 64 && o[1]! <= 127) || o[0] == 127 || o[0] == 0;
}

/// Looks for the router on the home network (SSDP), for up to [wait].
Future<UpnpRouter?> findRouter({Duration wait = const Duration(seconds: 3)}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final locations = <String>{};
  try {
    socket.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d == null) return;
      final text = utf8.decode(d.data, allowMalformed: true);
      final m = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true).firstMatch(text);
      if (m != null) locations.add(m.group(1)!);
    });
    for (final st in const [
      'urn:schemas-upnp-org:device:InternetGatewayDevice:1',
      'urn:schemas-upnp-org:device:InternetGatewayDevice:2',
    ]) {
      final msg = 'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: $st\r\n\r\n';
      socket.send(utf8.encode(msg), InternetAddress('239.255.255.250'), 1900);
    }
    final end = DateTime.now().add(wait);
    while (DateTime.now().isBefore(end)) {
      await Future.delayed(const Duration(milliseconds: 200));
      for (final loc in locations.toList()) {
        final r = await _describe(loc);
        if (r != null) return r;
        locations.remove(loc);
      }
    }
    return null;
  } finally {
    socket.close();
  }
}

/// Reads a router's description for its port-forwarding service. Only from
/// an address on the home network: an answer pointing elsewhere is ignored.
Future<UpnpRouter?> _describe(String location) async {
  final uri = Uri.tryParse(location);
  if (uri == null || uri.scheme != 'http' || !isPrivateIpv4(uri.host)) return null;
  try {
    final resp = await http.get(uri).timeout(const Duration(seconds: 4));
    if (resp.statusCode != 200 || resp.bodyBytes.length > 512 * 1024) return null;
    final doc = XmlDocument.parse(resp.body);
    String text(XmlElement e, String name) => e.findElements(name).firstOrNull?.innerText.trim() ?? '';
    final base = doc.findAllElements('URLBase').firstOrNull?.innerText.trim();
    final root = Uri.parse(base != null && base.isNotEmpty ? base : location);
    final name = doc.findAllElements('friendlyName').firstOrNull?.innerText.trim() ?? 'UpnpRouter';
    for (final type in _wanServices) {
      for (final s in doc.findAllElements('service')) {
        if (text(s, 'serviceType') != type) continue;
        final control = root.resolve(text(s, 'controlURL'));
        if (!isPrivateIpv4(control.host)) return null;
        return UpnpRouter(controlUrl: control.toString(), serviceType: type, name: name);
      }
    }
  } catch (_) {}
  return null;
}

Future<XmlDocument> _soap(UpnpRouter r, String action, Map<String, String> args) async {
  final body = StringBuffer()
    ..write('<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" ')
    ..write('s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>')
    ..write('<u:$action xmlns:u="${r.serviceType}">');
  for (final MapEntry(:key, :value) in args.entries) {
    body.write('<$key>${const HtmlEscape().convert(value)}</$key>');
  }
  body.write('</u:$action></s:Body></s:Envelope>');
  final resp = await http
      .post(Uri.parse(r.controlUrl),
          headers: {'Content-Type': 'text/xml; charset="utf-8"', 'SOAPAction': '"${r.serviceType}#$action"'},
          body: body.toString())
      .timeout(const Duration(seconds: 6));
  final doc = XmlDocument.parse(resp.body);
  if (resp.statusCode != 200) {
    final code = doc.findAllElements('errorCode').firstOrNull?.innerText ?? '${resp.statusCode}';
    final desc = doc.findAllElements('errorDescription').firstOrNull?.innerText ?? '';
    throw UpnpError('The router refused ($code${desc.isEmpty ? '' : ': $desc'})');
  }
  return doc;
}

/// The router's address on the internet.
Future<String> externalIp(UpnpRouter r) async {
  final doc = await _soap(r, 'GetExternalIPAddress', {});
  final ip = doc.findAllElements('NewExternalIPAddress').firstOrNull?.innerText.trim() ?? '';
  if (ip.isEmpty) throw const UpnpError("The router didn't say its internet address");
  return ip;
}

/// Forwards [port] ([protocol] "TCP" or "UDP") on the router to the same port
/// on [client] (this PC's home network address), for [lease]. Routers that
/// only allow lasting forwards get one (the app removes it when done).
Future<void> addMapping(UpnpRouter r, {required int port, required String protocol, required String client, Duration lease = const Duration(hours: 1)}) async {
  Map<String, String> args(int seconds) => {
        'NewRemoteHost': '',
        'NewExternalPort': '$port',
        'NewProtocol': protocol,
        'NewInternalPort': '$port',
        'NewInternalClient': client,
        'NewEnabled': '1',
        'NewPortMappingDescription': 'VN Pathfinder remote play',
        'NewLeaseDuration': '$seconds',
      };
  try {
    await _soap(r, 'AddPortMapping', args(lease.inSeconds));
  } on UpnpError catch (e) {
    // 725: OnlyPermanentLeasesSupported.
    if (!e.message.contains('725')) rethrow;
    await _soap(r, 'AddPortMapping', args(0));
  }
}

Future<void> deleteMapping(UpnpRouter r, {required int port, required String protocol}) async {
  try {
    await _soap(r, 'DeletePortMapping', {'NewRemoteHost': '', 'NewExternalPort': '$port', 'NewProtocol': protocol});
  } catch (_) {
    // Already gone, or the router went away: nothing to undo.
  }
}
