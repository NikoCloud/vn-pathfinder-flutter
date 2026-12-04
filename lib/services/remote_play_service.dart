import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../utils/app_paths.dart';

/// Remote play (#49): the pieces that don't need Flutter. The stream itself
/// is a separate program, `remote_play.exe`, shipped beside the app. It runs
/// only when the app starts it, and takes its orders on stdin (see the host's
/// control.rs).

/// The port the host listens on.
const remotePlayPort = 8777;

/// HTTPS, over Tailscale with its certificate for this PC's name.
const remotePlayHttpsPort = 8778;

/// How long a pairing code stays valid.
const pairingSeconds = 300;

/// A phone allowed to use remote play.
class PairedDevice {
  final String id;
  final String name;

  /// The phone's key, in hex. The host checks each request's signature with it.
  final String key;
  final DateTime pairedAt;
  const PairedDevice({required this.id, required this.name, required this.key, required this.pairedAt});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'key': key, 'paired_at': pairedAt.toIso8601String()};

  static PairedDevice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], key = j['key'];
    if (id is! String || key is! String || id.isEmpty || key.isEmpty) return null;
    return PairedDevice(
      id: id,
      name: (j['name'] as String?) ?? 'Phone',
      key: key,
      pairedAt: DateTime.tryParse(j['paired_at'] as String? ?? '') ?? DateTime.now(),
    );
  }
}

/// Where paired phones are kept: in the app's data folder, never in settings
/// (which are copied around more freely).
String get pairedDevicesFile => appDataPath('remote_play.json');

List<PairedDevice> loadPairedDevices([String? path]) {
  final f = File(path ?? pairedDevicesFile);
  if (!f.existsSync()) return const [];
  try {
    final j = jsonDecode(f.readAsStringSync());
    final list = j is Map ? j['devices'] : null;
    if (list is! List) return const [];
    return [for (final d in list) ?PairedDevice.fromJson(d)];
  } catch (_) {
    return const [];
  }
}

void savePairedDevices(List<PairedDevice> devices, [String? path]) {
  final f = File(path ?? pairedDevicesFile);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({'devices': [for (final d in devices) d.toJson()]}));
}

/// A pairing in progress: the one-time secret the QR code carries and the
/// 6-digit code for typing. Neither crosses the network.
class Pairing {
  final String secret;
  final String code;
  final DateTime until;
  const Pairing({required this.secret, required this.code, required this.until});

  /// What the QR code holds: the link, with the secret after `#` so the
  /// browser never sends it anywhere.
  String qrData(String link) => '$link/#p=$secret';

  static Pairing create({Random? random}) {
    final r = random ?? Random.secure();
    final bytes = List<int>.generate(24, (_) => r.nextInt(256));
    final secret = base64Url.encode(bytes).replaceAll('=', '');
    final code = List.generate(6, (_) => r.nextInt(10)).join();
    return Pairing(secret: secret, code: code, until: DateTime.now().add(const Duration(seconds: pairingSeconds)));
  }
}

/// What Tailscale says about this PC.
class TailscaleInfo {
  /// The PC's name on the tailnet, without the trailing dot
  /// (`pc.tail1234.ts.net`). Empty when only the address is known.
  final String name;

  /// Its Tailscale IPv4 address.
  final String ip;

  /// Signed in and connected.
  final bool running;

  /// HTTPS certificates are switched on for the tailnet.
  final bool https;

  /// Found through the tailscale command (false: only an adapter was seen).
  final bool fromCli;

  /// The tailscale command that answered, for `tailscale cert`.
  final String exe;

  const TailscaleInfo(
      {this.name = '', this.ip = '', this.running = false, this.https = false, this.fromCli = false, this.exe = ''});

  /// The address a phone on the tailnet uses: the name when known, else the IP.
  String get host => name.isNotEmpty ? name : ip;
}

/// Reads `tailscale status --json`.
TailscaleInfo? parseTailscaleStatus(String json, {String exe = ''}) {
  try {
    final j = jsonDecode(json);
    if (j is! Map) return null;
    final self = j['Self'];
    final ips = self is Map ? self['TailscaleIPs'] : null;
    final ip = ips is List ? ips.whereType<String>().firstWhere((a) => a.contains('.'), orElse: () => '') : '';
    var name = self is Map ? (self['DNSName'] as String? ?? '') : '';
    if (name.endsWith('.')) name = name.substring(0, name.length - 1);
    final certs = j['CertDomains'];
    return TailscaleInfo(
      name: name,
      ip: ip,
      running: j['BackendState'] == 'Running',
      https: certs is List && certs.isNotEmpty,
      fromCli: true,
      exe: exe,
    );
  } catch (_) {
    return null;
  }
}

/// Whether [ip] is in Tailscale's address range, 100.64.0.0/10.
bool isTailscaleIp(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final a = int.tryParse(parts[0]), b = int.tryParse(parts[1]);
  return a == 100 && b != null && b >= 64 && b <= 127;
}

/// Finds Tailscale on this PC: its command first, then a network adapter in
/// its range. Null when neither is there. Runs nothing that goes online.
Future<TailscaleInfo?> detectTailscale() async {
  // Where Tailscale installs itself. On Windows only there: a bare
  // "tailscale" is looked for in the current folder and every PATH folder
  // first, where anything could be waiting under that name.
  final candidates = [
    if (Platform.isWindows) p.join(Platform.environment['ProgramFiles'] ?? r'C:\Program Files', 'Tailscale', 'tailscale.exe'),
    if (Platform.isMacOS) '/Applications/Tailscale.app/Contents/MacOS/Tailscale',
    if (!Platform.isWindows) 'tailscale',
  ];
  for (final exe in candidates) {
    try {
      final r = await Process.run(exe, ['status', '--json']).timeout(const Duration(seconds: 5));
      // Exits non-zero when stopped or signed out, but still prints JSON.
      final info = parseTailscaleStatus(r.stdout as String, exe: exe);
      if (info != null) return info;
    } catch (_) {
      // Not this one.
    }
  }
  try {
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in nic.addresses) {
        if (isTailscaleIp(a.address)) return TailscaleInfo(ip: a.address, running: true);
      }
    }
  } catch (_) {}
  return null;
}

/// The link a phone opens. [useTailscale] switches to the tailnet address
/// when Tailscale is there and connected; [https] (the host serves HTTPS with
/// Tailscale's certificate) makes it a secure link by the PC's name.
String? remotePlayLink({String? lan, TailscaleInfo? tailscale, required bool useTailscale, bool https = false}) {
  if (useTailscale && tailscale != null && tailscale.running && tailscale.host.isNotEmpty) {
    if (https && tailscale.name.isNotEmpty) return 'https://${tailscale.name}:$remotePlayHttpsPort';
    return 'http://${tailscale.host}:$remotePlayPort';
  }
  if (lan == null || lan.isEmpty) return null;
  return 'http://$lan:$remotePlayPort';
}

/// The link for away from home through the router's forwarded port.
String? remotePlayInternetLink(String? publicIp) =>
    publicIp == null || publicIp.isEmpty ? null : 'http://$publicIp:$remotePlayPort';

/// Asks Tailscale for this PC's HTTPS certificate (Let's Encrypt, for its
/// tailnet name), written to the app's data folder. Tailscale keeps it and
/// renews it when it's near its end. Returns the files, or throws with what
/// Tailscale said.
Future<(String, String)> fetchTailscaleCert(TailscaleInfo ts) async {
  final dir = Directory(appDataPath('remote_play_tls'))..createSync(recursive: true);
  final cert = p.join(dir.path, 'cert.pem'), key = p.join(dir.path, 'key.pem');
  final r = await Process.run(ts.exe, ['cert', '--cert-file', cert, '--key-file', key, ts.name])
      .timeout(const Duration(seconds: 90));
  if (r.exitCode != 0 || !File(cert).existsSync() || !File(key).existsSync()) {
    final said = '${r.stderr}'.trim().split('\n').first;
    throw said.isEmpty ? 'tailscale cert failed (${r.exitCode})' : said;
  }
  return (cert, key);
}

/// The host program beside the app's own executable.
String get remotePlayExe => p.join(p.dirname(Platform.resolvedExecutable), 'remote_play.exe');
