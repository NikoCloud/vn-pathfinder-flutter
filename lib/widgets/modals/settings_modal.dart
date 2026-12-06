import 'dart:async';
import 'dart:io';
import '../../services/folder_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_windows/webview_windows.dart';
import '../../theme.dart';
import '../../providers/settings_provider.dart';
import '../../providers/feed_provider.dart';
import '../../providers/app_update_provider.dart';
import '../../services/app_update_service.dart';
import '../../services/disk_space.dart';
import '../common/kit.dart';
import 'app_update_dialog.dart';
import '../../services/metadata_service.dart';
import '../../services/scraping_service.dart';
import 'orphan_scanner_modal.dart';
import 'local_fill_dialog.dart';
import 'remote_play_panel.dart';
import '../../services/library_local_fetch.dart' show libraryLocalFetchReady;
import '../../services/crash_log.dart';
import '../../utils/app_paths.dart';
import '../../services/extraction_service.dart' show findSevenZip;
import '../../services/whats_new.dart';
import '../common/release_notes.dart';
import '../whats_new_overlay.dart';

part 'settings/general_panel.dart';
part 'settings/network_panel.dart';
part 'settings/site_logins.dart';
part 'settings/appearance_panel.dart';
part 'settings/archives_panel.dart';
part 'settings/feed_panel.dart';
part 'settings/about_panel.dart';

// ── Entry point ───────────────────────────────────────────────────────────────

/// Opens Settings, on the Remote play page when [remotePlay].
void showSettingsModal(BuildContext context, {bool remotePlay = false}) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => SettingsModal(remotePlay: remotePlay),
  );
}

// ── Tab enum ──────────────────────────────────────────────────────────────────

enum _Tab { general, network, remotePlay, appearance, archives, feed, about }

// ── Root modal widget ─────────────────────────────────────────────────────────

class SettingsModal extends ConsumerStatefulWidget {
  final bool remotePlay;
  const SettingsModal({super.key, this.remotePlay = false});

  @override
  ConsumerState<SettingsModal> createState() => _SettingsModalState();
}

class _SettingsModalState extends ConsumerState<SettingsModal> {
  late _Tab _tab = widget.remotePlay ? _Tab.remotePlay : _Tab.general;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 640),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.bgSecondary,
            borderRadius: AppRadius.borderLg,
            border: Border.all(color: AppColors.borderLight),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.6),
                blurRadius: 40,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: AppRadius.borderLg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ModalHeader(onClose: () => Navigator.of(context).pop()),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TabSidebar(
                        selected: _tab,
                        onSelect: (t) => setState(() => _tab = t),
                      ),
                      VerticalDivider(
                          width: 1, thickness: 1, color: AppColors.border),
                      Expanded(child: _buildPanel()),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel() {
    return switch (_tab) {
      _Tab.general    => const _GeneralPanel(),
      _Tab.network    => const _NetworkPanel(),
      _Tab.remotePlay => const RemotePlayPanel(),
      _Tab.appearance => const _AppearancePanel(),
      _Tab.archives   => const _ArchivesPanel(),
      _Tab.feed       => const _FeedPanel(),
      _Tab.about      => const _AboutPanel(),
    };
  }
}

// ── Modal header ──────────────────────────────────────────────────────────────

class _ModalHeader extends StatelessWidget {
  final VoidCallback onClose;
  const _ModalHeader({required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.settings_outlined,
              size: 16, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Text(
            'Settings',
            style: AppText.ui(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const Spacer(),
          _CloseButton(onTap: onClose),
        ],
      ),
    );
  }
}

class _CloseButton extends StatefulWidget {
  final VoidCallback onTap;
  const _CloseButton({required this.onTap});

  @override
  State<_CloseButton> createState() => _CloseButtonState();
}

class _CloseButtonState extends State<_CloseButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: _hovered
                ? AppColors.danger.withValues(alpha: 0.2)
                : Colors.transparent,
            borderRadius: AppRadius.borderXs,
          ),
          child: Icon(Icons.close,
              size: 14,
              color: _hovered ? AppColors.danger : AppColors.textMuted),
        ),
      ),
    );
  }
}

// ── Tab sidebar ───────────────────────────────────────────────────────────────

class _TabSidebar extends StatelessWidget {
  final _Tab selected;
  final ValueChanged<_Tab> onSelect;

  const _TabSidebar({required this.selected, required this.onSelect});

  static const _tabs = [
    (_Tab.general,    Icons.tune_outlined,        'General'),
    (_Tab.network,    Icons.wifi_outlined,         'Network'),
    (_Tab.remotePlay, Icons.phone_android_outlined, 'Remote play'),
    (_Tab.appearance, Icons.palette_outlined,      'Appearance'),
    (_Tab.archives,   Icons.folder_zip_outlined,   'Archives'),
    (_Tab.feed,       Icons.rss_feed_outlined,     'Feed'),
    (_Tab.about,      Icons.info_outline,          'About'),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 160,
      child: ColoredBox(
        color: AppColors.bgCard,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: _tabs
              .map((t) => _SidebarTab(
                    icon: t.$2,
                    label: t.$3,
                    selected: selected == t.$1,
                    onTap: () => onSelect(t.$1),
                  ))
              .toList(),
        ),
      ),
    );
  }
}

class _SidebarTab extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SidebarTab> createState() => _SidebarTabState();
}

class _SidebarTabState extends State<_SidebarTab> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.selected
        ? AppColors.bgActive
        : _hovered
            ? AppColors.bgHover
            : Colors.transparent;
    final fg = widget.selected ? AppColors.accentLight : AppColors.textSecondary;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            children: [
              if (widget.selected)
                Container(
                  width: 2,
                  height: 14,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                )
              else
                const SizedBox(width: 12),
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: AppText.ui(
                  fontSize: 12,
                  fontWeight:
                      widget.selected ? FontWeight.w600 : FontWeight.w400,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// PANELS
// ══════════════════════════════════════════════════════════════════════════════

// ── Shared panel scaffold ─────────────────────────────────────────────────────

class _PanelScroll extends StatelessWidget {
  final List<Widget> children;
  const _PanelScroll({required this.children});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.bgSecondary,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: children,
      ),
    );
  }
}

// ── Shared setting widgets ────────────────────────────────────────────────────

class _SettingGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SettingGroup({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: AppText.ui(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: AppRadius.borderMd,
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: children
                .expand((w) sync* {
                  yield w;
                  if (w != children.last) {
                    yield Divider(
                        height: 1, thickness: 1, color: AppColors.border);
                  }
                })
                .toList(),
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}

class _SettingRow extends StatelessWidget {
  final String label;
  final String? subtitle;
  final Widget trailing;

  const _SettingRow({
    required this.label,
    this.subtitle,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: AppText.ui(
                        fontSize: 13, color: AppColors.textPrimary)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!,
                      style: AppText.ui(
                          fontSize: 11, color: AppColors.textMuted)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          trailing,
        ],
      ),
    );
  }
}

class _ToggleSwitch extends ConsumerWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool disabled;

  const _ToggleSwitch({
    required this.value,
    required this.onChanged,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TapTarget(
      onTap: disabled ? null : () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 36,
        height: 20,
        decoration: BoxDecoration(
          color: disabled
              ? AppColors.bgHover
              : value
                  ? AppColors.accent
                  : AppColors.bgInput,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: disabled
                ? AppColors.border
                : value
                    ? AppColors.accentDim
                    : AppColors.borderLight,
          ),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 14,
            height: 14,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: disabled
                  ? AppColors.textMuted
                  : value
                      ? Colors.white
                      : AppColors.textMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

class _SmallButton extends StatefulWidget {
  final String label;
  final VoidCallback? onTap;
  final bool primary;

  const _SmallButton(this.label,
      {this.onTap, this.primary = false});

  @override
  State<_SmallButton> createState() => _SmallButtonState();
}

class _SmallButtonState extends State<_SmallButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.primary
        ? (_hovered ? AppColors.accentLight : AppColors.accent)
        : (_hovered ? AppColors.bgActive : AppColors.bgHover);

    final fg = widget.primary ? Colors.white : AppColors.textSecondary;

    final border =
        widget.primary ? AppColors.accentDim : AppColors.borderLight;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: TapTarget(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: AppRadius.borderSm,
            border: Border.all(color: border),
          ),
          child: Text(
            widget.label,
            style: AppText.ui(
                fontSize: 12, fontWeight: FontWeight.w500, color: fg),
          ),
        ),
      ),
    );
  }
}

// ── Slider row (General, Appearance, Archives) ─────────────────────────────────

class _SliderRow extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String label;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.label,
    required this.onChanged,
  });

  @override
  State<_SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<_SliderRow> {
  late double _val;

  @override
  void initState() {
    super.initState();
    _val = widget.value;
  }

  @override
  void didUpdateWidget(_SliderRow old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _val = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 140,
          child: VpSlider(
            value: _val.clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            activeColor: AppColors.accent,
            inactiveColor: AppColors.bgInput,
            thumbRadius: 6,
            semanticFormatter: (_) => widget.label,
            onChanged: (v) => setState(() => _val = v),
            onChangeEnd: widget.onChanged,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 42,
          child: Text(
            widget.label,
            style: AppText.ui(
                fontSize: 12, color: AppColors.textSecondary),
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }
}
