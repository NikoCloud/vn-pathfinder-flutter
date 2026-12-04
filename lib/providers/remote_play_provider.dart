import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/remote_play_service.dart';
import 'settings_provider.dart';

enum RemotePlayStatus { off, starting, running, failed }

/// A phone that has the pairing code and waits for the user's answer.
class PairRequest {
  final String device;
  final String name;
  final String key;
  const PairRequest({required this.device, required this.name, required this.key});
}

class RemotePlayState {
  final RemotePlayStatus status;

  /// Why it isn't running, when it failed.
  final String error;

  /// This PC's address on the home network, as the host sees it.
  final String? lan;
  final List<PairedDevice> devices;

  /// Paired phones streaming right now.
  final Set<String> connected;
  final Pairing? pairing;
  final PairRequest? request;

  /// Last pairing's outcome, shown under the button.
  final String pairNote;
  final TailscaleInfo? tailscale;

  /// Tailscale has been looked for at least once.
  final bool tailscaleChecked;

  const RemotePlayState({
    this.status = RemotePlayStatus.off,
    this.error = '',
    this.lan,
    this.devices = const [],
    this.connected = const {},
    this.pairing,
    this.request,
    this.pairNote = '',
    this.tailscale,
    this.tailscaleChecked = false,
  });

  RemotePlayState copyWith({
    RemotePlayStatus? status,
    String? error,
    String? lan,
    List<PairedDevice>? devices,
    Set<String>? connected,
    Pairing? Function()? pairing,
    PairRequest? Function()? request,
    String? pairNote,
    TailscaleInfo? Function()? tailscale,
    bool? tailscaleChecked,
  }) =>
      RemotePlayState(
        status: status ?? this.status,
        error: error ?? this.error,
        lan: lan ?? this.lan,
        devices: devices ?? this.devices,
        connected: connected ?? this.connected,
        pairing: pairing != null ? pairing() : this.pairing,
        request: request != null ? request() : this.request,
        pairNote: pairNote ?? this.pairNote,
        tailscale: tailscale != null ? tailscale() : this.tailscale,
        tailscaleChecked: tailscaleChecked ?? this.tailscaleChecked,
      );
}

/// Starts and stops the host with the setting (and Lockdown), and runs
/// pairing. The host is a child of the app: it ends when the app does.
class RemotePlayNotifier extends StateNotifier<RemotePlayState> {
  final Ref ref;
  Process? _host;
  Timer? _pairTimer;
  final _stderr = <String>[];

  RemotePlayNotifier(this.ref) : super(RemotePlayState(devices: loadPairedDevices())) {
    ref.listen<(bool, bool)>(
      settingsProvider.select((s) => (s.remotePlay, s.lockdown)),
      (_, next) => _apply(next.$1 && !next.$2),
      fireImmediately: true,
    );
    ref.listen<bool>(settingsProvider.select((s) => s.remotePlayTailscale), (_, on) {
      _sendNetwork();
      if (on && !state.tailscaleChecked) unawaited(checkTailscale());
    });
  }

  /// Tells the host who may connect: with "I use Tailscale" and Tailscale
  /// connected, only this PC and the tailnet, not the rest of the local
  /// network. Not connected, the link falls back to the home network address,
  /// so the home network stays open. Also gives the host this PC's Tailscale
  /// name, the one name besides its addresses it answers to.
  void _sendNetwork() {
    final ts = state.tailscale;
    final useTailscale = ref.read(settingsProvider).remotePlayTailscale;
    _send({
      't': 'network',
      'tailscale_only': useTailscale && ts != null && ts.running,
      'names': [if (ts != null && ts.name.isNotEmpty) ts.name],
    });
  }

  void _apply(bool on) {
    if (on && _host == null && state.status != RemotePlayStatus.starting) {
      unawaited(_start());
    } else if (!on) {
      _stop();
    }
  }

  Future<void> _start() async {
    final exe = remotePlayExe;
    if (!File(exe).existsSync()) {
      state = state.copyWith(status: RemotePlayStatus.failed, error: "This copy of VN Pathfinder doesn't include remote play (remote_play.exe is missing from its folder).");
      return;
    }
    state = state.copyWith(status: RemotePlayStatus.starting, error: '');
    _stderr.clear();
    try {
      final proc = await Process.start(exe, ['--serve']);
      _host = proc;
      proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_onLine);
      proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
        _stderr.add(l);
        if (_stderr.length > 20) _stderr.removeAt(0);
      });
      _send({'t': 'init', 'devices': [for (final d in state.devices) {'id': d.id, 'key': d.key}]});
      _sendNetwork();
      if (!state.tailscaleChecked) unawaited(checkTailscale());
      unawaited(proc.exitCode.then((code) => _onExit(proc, code)));
    } catch (e) {
      _host = null;
      state = state.copyWith(status: RemotePlayStatus.failed, error: 'Remote play could not start: $e');
    }
  }

  void _stop() {
    final proc = _host;
    _host = null;
    _pairTimer?.cancel();
    if (proc != null) {
      // Closing its input ends it; kill in case it doesn't.
      unawaited(proc.stdin.close().catchError((_) {}));
      Future.delayed(const Duration(seconds: 2), () => proc.kill());
    }
    if (mounted) {
      state = state.copyWith(status: RemotePlayStatus.off, error: '', connected: const {}, pairing: () => null, request: () => null);
    }
  }

  void _onExit(Process proc, int code) {
    if (_host != proc || !mounted) return; // stopped on purpose
    _host = null;
    final last = _stderr.isEmpty ? '' : ' (${_stderr.last})';
    state = state.copyWith(
      status: RemotePlayStatus.failed,
      error: state.error.isNotEmpty ? state.error : 'Remote play stopped unexpectedly, code $code$last.',
      connected: const {},
      pairing: () => null,
      request: () => null,
    );
  }

  void _send(Map<String, dynamic> msg) {
    try {
      _host?.stdin.writeln(jsonEncode(msg));
    } catch (_) {}
  }

  void _onLine(String line) {
    if (!mounted) return;
    Map<String, dynamic> m;
    try {
      m = Map<String, dynamic>.from(jsonDecode(line) as Map);
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'ready':
        state = state.copyWith(status: RemotePlayStatus.running, lan: m['lan'] as String?);
      case 'error':
        state = state.copyWith(error: m['message'] as String? ?? 'Remote play failed');
      case 'connected':
        state = state.copyWith(connected: {for (final d in (m['devices'] as List? ?? const [])) d as String});
      case 'pair_request':
        _pairTimer?.cancel();
        state = state.copyWith(
          pairing: () => null,
          pairNote: '',
          request: () => PairRequest(device: m['device'] as String, name: m['name'] as String? ?? 'Phone', key: m['key'] as String),
        );
      case 'pair_failed':
        _pairTimer?.cancel();
        state = state.copyWith(pairing: () => null, pairNote: 'Pairing called off: ${m['reason'] ?? 'it failed'}. Start again.');
    }
  }

  /// Opens a pairing for [pairingSeconds].
  void startPairing() {
    if (state.status != RemotePlayStatus.running) return;
    final pairing = Pairing.create();
    _send({'t': 'pair', 'secret': pairing.secret, 'code': pairing.code, 'seconds': pairingSeconds});
    _pairTimer?.cancel();
    _pairTimer = Timer(const Duration(seconds: pairingSeconds), () {
      if (mounted && state.pairing == pairing) state = state.copyWith(pairing: () => null, pairNote: 'The code ran out. Start again.');
    });
    state = state.copyWith(pairing: () => pairing, pairNote: '');
  }

  void cancelPairing() {
    _pairTimer?.cancel();
    _send({'t': 'pair_cancel'});
    state = state.copyWith(pairing: () => null, pairNote: '');
  }

  /// The user's answer to a phone asking to pair.
  void answer(bool allow) {
    final r = state.request;
    if (r == null) return;
    var devices = state.devices;
    if (allow) {
      devices = [
        ...devices.where((d) => d.id != r.device),
        PairedDevice(id: r.device, name: r.name, key: r.key, pairedAt: DateTime.now()),
      ];
      savePairedDevices(devices);
    }
    _send({'t': allow ? 'allow' : 'deny', 'device': r.device});
    state = state.copyWith(request: () => null, devices: devices, pairNote: allow ? '${r.name} is paired.' : 'Not paired.');
  }

  /// Forgets a phone: it can't connect again until paired again, and a
  /// stream it has open is dropped.
  void remove(String id) {
    final devices = state.devices.where((d) => d.id != id).toList();
    savePairedDevices(devices);
    _send({'t': 'revoke', 'device': id});
    state = state.copyWith(devices: devices, connected: state.connected.difference({id}));
  }

  Future<void> checkTailscale() async {
    final info = await detectTailscale();
    if (!mounted) return;
    state = state.copyWith(tailscale: () => info, tailscaleChecked: true);
    _sendNetwork();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}

final remotePlayProvider = StateNotifierProvider<RemotePlayNotifier, RemotePlayState>((ref) => RemotePlayNotifier(ref));
