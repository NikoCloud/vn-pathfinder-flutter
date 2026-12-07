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
    final link =
        remotePlayLink(lan: rp.lan, tailscale: rp.tailscale, useTailscale: settings.remotePlayTailscale, https: rp.https);
    final tailscaleOnly = settings.remotePlayTailscale && (rp.tailscale?.running ?? false);
    final awayLink = settings.remotePlayRouter && !tailscaleOnly ? remotePlayInternetLink(rp.publicIp) : null;

    return ColoredBox(
      color: AppColors.bgSecondary,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Play your games on your phone while they run on this PC. The phone opens a page in its browser that shows '
            'your library: pick a game and it starts here, streamed to the phone. There is nothing to install on it. Your '
            'games and saves stay on this PC, so you carry on where you left off.',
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
            _RouterSection(rp: rp, settings: settings, enabled: on),
          ]),

          _Group(title: 'PAIRING', children: [
            _Dim(enabled: running, child: _PairingSection(rp: rp, link: link, awayLink: awayLink)),
          ]),

          _Group(title: 'ON THE PHONE', children: [
            _Dim(
              enabled: on,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: Checkbox(
                            value: settings.remotePlayPcView,
                            onChanged: (v) => ref.read(settingsProvider.notifier).setRemotePlayPcView(v ?? false),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text("Let phones show this app's window (PC view)",
                              style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Off, a phone sees only your library and the game it starts. On, it can also switch to VN '
                      "Pathfinder's own window and use the whole app as you would here, settings and downloads included.",
                      style: AppText.ui(fontSize: 11, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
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
            'Remote play streams only the games VN Pathfinder starts (and its own window, with PC view on), and only to '
            'phones paired here.',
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
            'Without Tailscale, remote play works only on the same network as this PC, such as your home Wi-Fi, unless '
            'you turn on the router option below.\n\n'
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
          if (ticked && ts != null && ts.running && rp.https) ...[
            const SizedBox(height: 6),
            Text(
              'The link is secure (HTTPS), so the phone can keep its screen on and add the page to its home screen. '
              'A phone paired on the old http:// link pairs once more on this one.',
              style: AppText.ui(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
          if (ticked && ts != null && ts.running && !rp.https && rp.httpsNote.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(rp.httpsNote, style: AppText.ui(fontSize: 11, color: AppColors.warning)),
          ],
          if (ticked && ts != null && ts.running && ts.fromCli && !ts.https) ...[
            const SizedBox(height: 6),
            Text(
              "Optional: switch on HTTPS Certificates in Tailscale's admin page (DNS settings), then Check again. The "
              'link becomes https://, and the phone can keep its screen on and add the page to its home screen. Without '
              "it, the link stays http://, still encrypted by Tailscale. As Tailscale's page says, certificates are "
              "listed in public logs, so this PC's tailnet name becomes public (nothing else about it).",
              style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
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

/// Away from home without Tailscale: the router forwards remote play's port
/// (UPnP). Plain steps, with what it does underneath.
class _RouterSection extends ConsumerStatefulWidget {
  final RemotePlayState rp;
  final AppSettings settings;
  final bool enabled;
  const _RouterSection({required this.rp, required this.settings, required this.enabled});

  @override
  ConsumerState<_RouterSection> createState() => _RouterSectionState();
}

class _RouterSectionState extends ConsumerState<_RouterSection> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final rp = widget.rp;
    final ticked = widget.settings.remotePlayRouter;
    final tailscaleOnly = widget.settings.remotePlayTailscale && (rp.tailscale?.running ?? false);
    final link = remotePlayInternetLink(rp.publicIp);
    final small = AppText.ui(fontSize: 11, color: AppColors.textSecondary);
    return _Dim(
      enabled: widget.enabled,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Checkbox(
                    value: ticked,
                    onChanged: (v) => ref.read(settingsProvider.notifier).setRemotePlayRouter(v ?? false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Away from home without Tailscale: open it through my router (experimental)',
                      style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Asks your router to pass remote play\'s connections from the internet to this PC. Tailscale is the better '
              'way when you can use it; this is for when you can\'t.',
              style: small,
            ),
            const SizedBox(height: 6),
            Text(
              'Experimental. Over the internet the page travels unencrypted, so on a network you don\'t trust (café or '
              'hotel Wi-Fi) someone could alter it and take over the phone\'s pairing. Use Tailscale if you can.',
              style: AppText.ui(fontSize: 11, color: AppColors.warning),
            ),
            if (ticked && tailscaleOnly) ...[
              const SizedBox(height: 6),
              Text('While remote play answers only over Tailscale, the router\'s forward isn\'t used.',
                  style: AppText.ui(fontSize: 11, color: AppColors.warning)),
            ],
            if (ticked && rp.routerNote.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(rp.routerNote, style: AppText.ui(fontSize: 11, color: rp.publicIp == null ? AppColors.warning : AppColors.textSecondary)),
            ],
            if (ticked && link != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(link,
                        style: AppText.ui(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.accent)),
                  ),
                  VpButton(
                    label: 'Copy',
                    icon: Icons.copy,
                    small: true,
                    tone: VpTone.quiet,
                    onTap: () => Clipboard.setData(ClipboardData(text: link)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'The link away from home. Pair the phone on this link once (on mobile data, or on your Wi-Fi if the '
                'router allows it): a phone paired on the home link pairs again here. Your provider can change this '
                'address now and then; the app shows the new one.',
                style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
              ),
            ],
            const SizedBox(height: 6),
            InkWell(
              onTap: () => setState(() => _details = !_details),
              child: Text(_details ? 'What this does ▴' : 'What this does ▾',
                  style: AppText.ui(fontSize: 11, color: AppColors.accent)),
            ),
            if (_details) ...[
              const SizedBox(height: 6),
              Text(
                'Your router is asked (with UPnP, on your home network only) to forward port $remotePlayPort, and the '
                'video\'s ports while a phone connects from outside, to this PC. Each forward lasts an hour and is '
                'renewed while remote play is on; turning this off, or remote play, removes them, and they lapse on '
                'their own if the app stops first. No server of ours is involved.\n\n'
                'Only paired phones get in: everyone else sees the pairing page, which needs the code shown here. '
                'The video and sound are encrypted, and a phone signs every request. The page itself travels '
                'unencrypted (http), so on a network you don\'t trust, someone could alter it on the way. Tailscale '
                'closes that.\n\n'
                'To check: your router\'s settings list the forwards it holds (look for UPnP or port forwarding); '
                'the ones from this app are named "VN Pathfinder remote play".',
                style: small,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PairingSection extends ConsumerStatefulWidget {
  final RemotePlayState rp;
  final String? link;

  /// The router's link away from home, when that's on: the QR can carry it
  /// instead of the home link, for pairing a phone that's away.
  final String? awayLink;
  const _PairingSection({required this.rp, required this.link, this.awayLink});

  @override
  ConsumerState<_PairingSection> createState() => _PairingSectionState();
}

class _PairingSectionState extends ConsumerState<_PairingSection> {
  bool _away = false;

  @override
  Widget build(BuildContext context) {
    final rp = widget.rp;
    final away = _away && widget.awayLink != null;
    final link = away ? widget.awayLink : widget.link;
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
              child: SizedBox(width: 168, height: 168, child: QrView(data: pairing.qrData(link))),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Scan this with the phone\'s camera.', style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
                  if (widget.awayLink != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        VpButton(
                          label: 'Home link',
                          small: true,
                          tone: away ? VpTone.quiet : VpTone.primary,
                          onTap: () => setState(() => _away = false),
                        ),
                        const SizedBox(width: 6),
                        VpButton(
                          label: 'Away link',
                          small: true,
                          tone: away ? VpTone.primary : VpTone.quiet,
                          onTap: () => setState(() => _away = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      away ? 'For a phone away from home, through your router.' : 'For a phone on your home network.',
                      style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
                    ),
                  ],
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
