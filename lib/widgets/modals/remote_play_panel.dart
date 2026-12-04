import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../../providers/remote_play_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/remote_play_service.dart';
import '../../theme.dart';
import '../common/kit.dart';

/// Settings → Remote play (#49). Always open to read, Tailscale's part above
/// all; the controls only work while remote play is on (Settings → Network).
class RemotePlayPanel extends ConsumerStatefulWidget {
  const RemotePlayPanel({super.key});

  @override
  ConsumerState<RemotePlayPanel> createState() => _RemotePlayPanelState();
}

class _RemotePlayPanelState extends ConsumerState<RemotePlayPanel> {
  @override
  void initState() {
    super.initState();
    // Looking for Tailscale is local and quick, and works with remote play off.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(remotePlayProvider.notifier).checkTailscale();
    });
  }

  @override
  Widget build(BuildContext context) {
    final rp = ref.watch(remotePlayProvider);
    final notifier = ref.read(remotePlayProvider.notifier);
    final settings = ref.watch(settingsProvider);
    final on = settings.remotePlay && !settings.lockdown;
    final running = rp.status == RemotePlayStatus.running;
    final link = remotePlayLink(lan: rp.lan, tailscale: rp.tailscale, useTailscale: settings.remotePlayTailscale);

    return ColoredBox(
      color: AppColors.bgSecondary,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Play VN Pathfinder and your games on your phone while they run on this PC. The phone opens a page in its '
            'browser; there is nothing to install on it. Your games and saves stay on this PC, so you carry on where you left off.',
            style: AppText.ui(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          _StatusLine(rp: rp, settings: settings),
          const SizedBox(height: 20),

          _Group(title: 'LINK', children: [
            _Dim(
              enabled: running,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Open this on your phone', style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            running ? (link ?? 'No network address found') : 'http://<this PC>:$remotePlayPort',
                            style: AppText.ui(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.accent),
                          ),
                        ),
                        VpButton(
                          label: 'Copy',
                          icon: Icons.copy,
                          small: true,
                          tone: VpTone.quiet,
                          onTap: running && link != null ? () => Clipboard.setData(ClipboardData(text: link)) : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      "Bookmark it on the phone, or add it to the home screen. A phone that isn't paired only sees the pairing page.",
                      style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ),
            _TailscaleSection(rp: rp, useTailscale: settings.remotePlayTailscale, enabled: on),
          ]),

          _Group(title: 'PAIRING', children: [
            _Dim(enabled: running, child: _PairingSection(rp: rp, link: link)),
          ]),

          _Group(title: 'PAIRED DEVICES', children: [
            if (rp.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text('No phones paired yet.', style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
              )
            else
              for (final d in rp.devices)
                _Dim(
                  enabled: on,
                  child: _DeviceRow(
                    device: d,
                    connected: rp.connected.contains(d.id),
                    onRemove: () => notifier.remove(d.id),
                  ),
                ),
          ]),

          Text(
            'The first time remote play starts, Windows asks whether it may use the network. Allow it on private networks. '
            "Remote play streams only VN Pathfinder's window and the games it starts, and only to phones paired here.",
            style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Greys out and blocks what can't be used yet, but leaves it readable.
class _Dim extends StatelessWidget {
  final bool enabled;
  final Widget child;
  const _Dim({required this.enabled, required this.child});

  @override
  Widget build(BuildContext context) =>
      enabled ? child : IgnorePointer(child: ExcludeFocus(child: Opacity(opacity: 0.45, child: child)));
}

class _Group extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Group({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: AppText.ui(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: AppColors.textMuted)),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: AppRadius.borderMd,
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.border),
                children[i],
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  final RemotePlayState rp;
  final AppSettings settings;
  const _StatusLine({required this.rp, required this.settings});

  @override
  Widget build(BuildContext context) {
    final (Color color, String text) = switch (rp.status) {
      _ when settings.lockdown => (AppColors.textMuted, 'Off: Lockdown is on. Remote play needs the network.'),
      _ when !settings.remotePlay => (AppColors.textMuted, 'Off. Turn it on in Settings → Network. You can read everything here first.'),
      RemotePlayStatus.running => (AppColors.statusPlaying, 'On. Waiting for phones on port $remotePlayPort.'),
      RemotePlayStatus.starting => (AppColors.warning, 'Starting…'),
      RemotePlayStatus.failed => (AppColors.danger, rp.error.isEmpty ? 'Remote play stopped.' : rp.error),
      RemotePlayStatus.off => (AppColors.textMuted, 'Off.'),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 4), child: _Dot(color: color)),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: AppText.ui(fontSize: 12, color: AppColors.textPrimary))),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({required this.color});

  @override
  Widget build(BuildContext context) =>
      Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class _TailscaleSection extends ConsumerWidget {
  final RemotePlayState rp;
  final bool useTailscale;
  final bool enabled;
  const _TailscaleSection({required this.rp, required this.useTailscale, required this.enabled});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ts = rp.tailscale;
    final String found;
    final Color foundColor;
    if (!rp.tailscaleChecked) {
      (found, foundColor) = ('Looking for Tailscale on this PC…', AppColors.textMuted);
    } else if (ts == null) {
      (found, foundColor) = ('Tailscale is not installed on this PC.', AppColors.textMuted);
    } else if (!ts.running) {
      (found, foundColor) = ('Tailscale is installed but not connected. Open it and sign in.', AppColors.warning);
    } else {
      (found, foundColor) = ('Found on this PC: ${ts.host}', AppColors.statusPlaying);
    }
    final ticked = useTailscale && enabled;

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Dim(
            enabled: enabled,
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Checkbox(
                    value: useTailscale,
                    onChanged: (v) => ref.read(settingsProvider.notifier).setRemotePlayTailscale(v ?? false),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(child: Text('I use Tailscale', style: AppText.ui(fontSize: 13, color: AppColors.textPrimary))),
              ],
            ),
          ),
          const SizedBox(height: 6),
          // Always readable and usable: this is how people find out about it.
          Text(
            'Without Tailscale, remote play works only on the same network as this PC, such as your home Wi-Fi. Nothing '
            'is reachable from outside it.\n\n'
            'With Tailscale it works anywhere. Tailscale links your own devices directly and encrypts everything between '
            'them, so the stream never passes through anyone else\'s server in a form they can read. Install it on this PC '
            'and on your phone, and sign in to the same account on both. It is free for personal use.',
            style: AppText.ui(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Dot(color: foundColor),
              const SizedBox(width: 8),
              Expanded(child: Text(found, style: AppText.ui(fontSize: 12, color: AppColors.textPrimary))),
              VpButton(label: 'Check again', small: true, tone: VpTone.quiet, onTap: () => ref.read(remotePlayProvider.notifier).checkTailscale()),
              const SizedBox(width: 6),
              VpButton(
                label: 'tailscale.com',
                icon: Icons.open_in_new,
                small: true,
                tone: VpTone.quiet,
                onTap: () => Process.run('explorer', ['https://tailscale.com/download']),
              ),
            ],
          ),
          if (ticked && ts != null && ts.running) ...[
            const SizedBox(height: 6),
            Text(
              'Remote play now answers only over Tailscale. Other devices on this network can\'t reach it.',
              style: AppText.ui(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
          if (ticked && (ts == null || !ts.running)) ...[
            const SizedBox(height: 6),
            Text(
              'Until Tailscale is connected, the link uses the home network address.',
              style: AppText.ui(fontSize: 11, color: AppColors.warning),
            ),
          ],
        ],
      ),
    );
  }
}

class _PairingSection extends ConsumerWidget {
  final RemotePlayState rp;
  final String? link;
  const _PairingSection({required this.rp, required this.link});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(remotePlayProvider.notifier);
    final req = rp.request;
    final pairing = rp.pairing;

    if (req != null) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(Icons.phone_android, size: 20, color: AppColors.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text('"${req.name}" wants to pair. Allow it only if it\'s your phone.',
                  style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
            ),
            VpButton(label: 'Deny', small: true, tone: VpTone.quiet, onTap: () => notifier.answer(false)),
            const SizedBox(width: 6),
            VpButton(label: 'Allow', small: true, tone: VpTone.primary, onTap: () => notifier.answer(true)),
          ],
        ),
      );
    }

    if (pairing != null && link != null) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(10),
              child: SizedBox(width: 168, height: 168, child: QrView(data: pairing.qrData(link!))),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Scan this with the phone\'s camera.', style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
                  const SizedBox(height: 10),
                  Text('Or open the link on the phone and type:', style: AppText.ui(fontSize: 12, color: AppColors.textSecondary)),
                  const SizedBox(height: 4),
                  SelectableText(
                    '${pairing.code.substring(0, 3)} ${pairing.code.substring(3)}',
                    style: AppText.mono(fontSize: 28, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Works once, for 5 minutes. You will be asked to allow the phone here.',
                    style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 10),
                  VpButton(label: 'Cancel', small: true, tone: VpTone.quiet, onTap: notifier.cancelPairing),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              rp.pairNote.isNotEmpty ? rp.pairNote : 'Pair each phone once. After that it connects by itself from the link.',
              style: AppText.ui(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
          VpButton(
            label: 'Pair a phone',
            icon: Icons.qr_code_2,
            small: true,
            tone: VpTone.primary,
            onTap: link == null ? null : notifier.startPairing,
          ),
        ],
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  final PairedDevice device;
  final bool connected;
  final VoidCallback onRemove;
  const _DeviceRow({required this.device, required this.connected, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final d = device.pairedAt;
    final date = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Tooltip(
            message: connected ? 'Connected now' : 'Not connected',
            child: _Dot(color: connected ? AppColors.statusPlaying : AppColors.textMuted.withValues(alpha: 0.5)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(device.name, style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
                Text(connected ? 'Connected now · paired $date' : 'Paired $date',
                    style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
              ],
            ),
          ),
          VpButton(
            label: 'Remove',
            small: true,
            tone: VpTone.quiet,
            tooltip: "It can't connect again until it's paired again",
            onTap: onRemove,
          ),
        ],
      ),
    );
  }
}

/// A QR code, drawn dark on whatever light box holds it.
class QrView extends StatelessWidget {
  final String data;
  const QrView({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final image = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
    return CustomPaint(painter: _QrPainter(image));
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount;
    final cell = size.shortestSide / n;
    final paint = Paint()..color = Colors.black;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (image.isDark(r, c)) canvas.drawRect(Rect.fromLTWH(c * cell, r * cell, cell + 0.5, cell + 0.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
