// #49: remote play's pairing, paired-phone store, Tailscale detection and link.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/remote_play_service.dart';

void main() {
  test('a pairing has a long secret and a 6-digit code; the secret rides after #', () {
    final pr = Pairing.create(random: Random(1));
    expect(pr.code, matches(RegExp(r'^\d{6}$')));
    expect(pr.secret.length, greaterThanOrEqualTo(32));
    expect(pr.secret, isNot(contains('=')));
    expect(pr.qrData('http://192.168.1.5:8777'), 'http://192.168.1.5:8777/#p=${pr.secret}');
  });

  test('paired phones are saved and read back; a bad file reads as none', () {
    final dir = Directory.systemTemp.createTempSync('vnpf_rp');
    try {
      final f = p.join(dir.path, 'remote_play.json');
      expect(loadPairedDevices(f), isEmpty);
      final d = PairedDevice(id: 'ab' * 16, name: 'Pixel', key: 'cd' * 32, pairedAt: DateTime(2026, 12, 4));
      savePairedDevices([d], f);
      final back = loadPairedDevices(f);
      expect(back.single.id, d.id);
      expect(back.single.key, d.key);
      expect(back.single.name, 'Pixel');
      File(f).writeAsStringSync('not json');
      expect(loadPairedDevices(f), isEmpty);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test("Tailscale's status is read for the name, address, connection and HTTPS", () {
    final info = parseTailscaleStatus('{"BackendState":"Running","Self":{"DNSName":"pc.tail1234.ts.net.",'
        '"TailscaleIPs":["100.101.102.103","fd7a:115c:a1e0::1"]},"CertDomains":["pc.tail1234.ts.net"]}')!;
    expect(info.name, 'pc.tail1234.ts.net');
    expect(info.ip, '100.101.102.103');
    expect(info.running, isTrue);
    expect(info.https, isTrue);
    final stopped = parseTailscaleStatus('{"BackendState":"Stopped","Self":{"DNSName":"","TailscaleIPs":[]}}')!;
    expect(stopped.running, isFalse);
    expect(stopped.https, isFalse);
    expect(parseTailscaleStatus('nope'), isNull);
  });

  test("Tailscale's range is 100.64.0.0/10", () {
    expect(isTailscaleIp('100.64.0.1'), isTrue);
    expect(isTailscaleIp('100.127.255.255'), isTrue);
    expect(isTailscaleIp('100.128.0.1'), isFalse);
    expect(isTailscaleIp('192.168.1.5'), isFalse);
  });

  test('the link uses the tailnet only when ticked and connected', () {
    const ts = TailscaleInfo(name: 'pc.tail1234.ts.net', ip: '100.101.102.103', running: true);
    expect(remotePlayLink(lan: '192.168.1.5', tailscale: ts, useTailscale: false), 'http://192.168.1.5:8777');
    expect(remotePlayLink(lan: '192.168.1.5', tailscale: ts, useTailscale: true), 'http://pc.tail1234.ts.net:8777');
    expect(remotePlayLink(lan: '192.168.1.5', tailscale: const TailscaleInfo(ip: '100.101.102.103', running: true), useTailscale: true),
        'http://100.101.102.103:8777');
    expect(remotePlayLink(lan: '192.168.1.5', tailscale: const TailscaleInfo(name: 'x'), useTailscale: true), 'http://192.168.1.5:8777',
        reason: 'not connected: falls back');
    expect(remotePlayLink(lan: null, tailscale: null, useTailscale: false), isNull);
  });

  test('with HTTPS served, the Tailscale link is https by name', () {
    const ts = TailscaleInfo(name: 'pc.tail1234.ts.net', ip: '100.101.102.103', running: true, https: true);
    expect(remotePlayLink(lan: '192.168.1.5', tailscale: ts, useTailscale: true, https: true), 'https://pc.tail1234.ts.net:8778');
    expect(remotePlayLink(lan: '192.168.1.5', tailscale: ts, useTailscale: false, https: true), 'http://192.168.1.5:8777',
        reason: 'the home network link stays plain');
    expect(
        remotePlayLink(lan: '192.168.1.5', tailscale: const TailscaleInfo(ip: '100.101.102.103', running: true), useTailscale: true, https: true),
        'http://100.101.102.103:8777',
        reason: 'the certificate is for the name, not the address');
  });
}
