import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/settings_provider.dart';
import '../services/whats_new.dart';
import '../theme.dart';
import 'common/kit.dart';
import 'modals/settings_modal.dart';
import 'tutorial_overlay.dart';

/// Whether the What's new screen is open. It opens once per [WhatsNew.id]:
/// at start after an update, or when a first run's tour ends, so the tour
/// comes first. Settings → About opens it again any time.
class WhatsNewNotifier extends StateNotifier<bool> {
  WhatsNewNotifier(this._ref) : super(false);
  final Ref _ref;

  void show() {
    _ref.read(settingsProvider.notifier).setWhatsNewSeen(currentWhatsNew.id);
    state = true;
  }

  void showIfNew() {
    if (_ref.read(settingsProvider).whatsNewSeen != currentWhatsNew.id) show();
  }

  void close() => state = false;
}

final whatsNewProvider = StateNotifierProvider<WhatsNewNotifier, bool>((ref) => WhatsNewNotifier(ref));

/// The What's new screen, over the app, dimmed behind. Sits after the tour in
/// the shell's stack.
class WhatsNewOverlay extends ConsumerStatefulWidget {
  const WhatsNewOverlay({super.key});

  @override
  ConsumerState<WhatsNewOverlay> createState() => _WhatsNewOverlayState();
}

class _WhatsNewOverlayState extends ConsumerState<WhatsNewOverlay> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // A first run starts with the tour; this follows when it ends.
      final s = ref.read(settingsProvider);
      final firstRun = !s.tutorialDone && s.libraryDir.isEmpty;
      if (!firstRun && ref.read(tutorialProvider) == null) ref.read(whatsNewProvider.notifier).showIfNew();
    });
  }

  void _go(WhatsNewAction action) {
    ref.read(whatsNewProvider.notifier).close();
    switch (action) {
      case WhatsNewAction.remotePlaySettings:
        showSettingsModal(context, remotePlay: true);
    }
  }

  void _tour() {
    ref.read(whatsNewProvider.notifier).close();
    ref.read(tutorialProvider.notifier).start();
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(whatsNewProvider)) return const SizedBox.shrink();
    final close = ref.read(whatsNewProvider.notifier).close;
    const w = currentWhatsNew;
    return Positioned.fill(
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
        child: Focus(
          autofocus: true,
          child: GestureDetector(
            onTap: close,
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.6),
              child: Center(
                child: GestureDetector(
                  onTap: () {}, // clicks on the panel stay on it
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 660,
                      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
                    ),
                    child: Material(
                      color: AppColors.bgCard,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                          borderRadius: AppRadius.borderMd, side: BorderSide(color: AppColors.border)),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Flexible(
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _Hero(w, onAction: w.action == null ? null : () => _go(w.action!)),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                                    child: Text('Also new in ${w.version}',
                                        style: AppText.ui(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0.6,
                                            color: AppColors.textMuted)),
                                  ),
                                  for (final item in w.items) _Item(item),
                                  const SizedBox(height: 12),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.fromLTRB(24, 12, 16, 12),
                            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text('Everything that changed: Settings → About → Changelog',
                                      style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
                                ),
                                VpButton(
                                  label: 'Take the tour',
                                  icon: Icons.help_outline,
                                  tone: VpTone.quiet,
                                  small: true,
                                  onTap: _tour,
                                ),
                                const SizedBox(width: 8),
                                VpButton(label: 'Got it', small: true, onTap: close),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The headline: big lettering over the accent colour, with a picture.
class _Hero extends StatelessWidget {
  final WhatsNew w;
  final VoidCallback? onAction;
  const _Hero(this.w, {this.onAction});

  @override
  Widget build(BuildContext context) {
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 18, offset: Offset(0, 4))];
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 26, 28, 26),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.accent, Color.lerp(AppColors.accent, const Color(0xFF0B1020), 0.75)!],
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("WHAT'S NEW IN ${w.version.toUpperCase()}",
                    style: AppText.ui(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                        color: AppColors.onArtSoft,
                        shadows: shadow)),
                const SizedBox(height: 8),
                Text(w.headline,
                    style: AppText.ui(
                        fontSize: 38,
                        fontWeight: FontWeight.w800,
                        height: 1.05,
                        color: AppColors.onArt,
                        shadows: shadow)),
                const SizedBox(height: 12),
                Text(w.pitch,
                    style: AppText.ui(fontSize: 14, height: 1.5, color: AppColors.onArt, shadows: shadow)),
                if (onAction != null && w.actionLabel != null) ...[
                  const SizedBox(height: 16),
                  VpButton(label: w.actionLabel!, icon: Icons.arrow_forward, tone: VpTone.glass, onTap: onAction),
                ],
              ],
            ),
          ),
          const SizedBox(width: 20),
          SizedBox(
            width: 150,
            height: 150,
            child: w.image != null
                ? Image.asset(w.image!, fit: BoxFit.contain)
                : w.icon != null
                    ? Icon(w.icon, size: 130, color: AppColors.onArt, shadows: _glow)
                    : const _RemotePlayArt(),
          ),
        ],
      ),
    );
  }
}

const _glow = [Shadow(color: Color(0x88000000), blurRadius: 20, offset: Offset(0, 6))];

/// A PC and a phone, drawn, for the remote play headline.
class _RemotePlayArt extends StatelessWidget {
  const _RemotePlayArt();

  @override
  Widget build(BuildContext context) {
    return const Stack(
      children: [
        Positioned(left: 0, top: 6, child: Icon(Icons.desktop_windows_rounded, size: 110, color: AppColors.onArt, shadows: _glow)),
        Positioned(right: 4, top: 22, child: Icon(Icons.wifi_rounded, size: 34, color: AppColors.onArtSoft, shadows: _glow)),
        Positioned(right: 0, bottom: 0, child: Icon(Icons.smartphone_rounded, size: 78, color: AppColors.onArt, shadows: _glow)),
      ],
    );
  }
}

class _Item extends StatelessWidget {
  final WhatsNewItem item;
  const _Item(this.item);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(item.icon, size: 18, color: AppColors.accent),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.title,
                    style: AppText.ui(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                const SizedBox(height: 2),
                Text(item.body, style: AppText.ui(fontSize: 13, height: 1.45, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
