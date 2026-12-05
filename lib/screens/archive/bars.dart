part of '../archive_screen.dart';

// ═══════════════════════════════════════════════════════════════════
// SUMMARY BAR
// ═══════════════════════════════════════════════════════════════════

class _SummaryBar extends StatelessWidget {
  final int total;
  final int totalBytes;
  final int extractedCount;
  const _SummaryBar({
    required this.total,
    required this.totalBytes,
    required this.extractedCount,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: AppColors.bgSecondary,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          '$total archives · ${fmtBytes(totalBytes)} total'
          '${extractedCount > 0 ? ' · $extractedCount extracted' : ''}',
          style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// BOTTOM ACTION BAR
// ═══════════════════════════════════════════════════════════════════

class _ActionBar extends StatelessWidget {
  final ArchiveItem? selected;
  final _ExState? exState;
  final bool isExtracted;
  final VoidCallback? onExtract;
  final VoidCallback? onDeleteArchive;
  final VoidCallback? onOpenFolder;
  final VoidCallback? onAssignPatch;

  const _ActionBar({
    required this.selected,
    required this.exState,
    required this.isExtracted,
    required this.onExtract,
    required this.onDeleteArchive,
    required this.onOpenFolder,
    required this.onAssignPatch,
  });

  bool get _canExtract {
    if (selected == null) return false;
    final t = selected!.type;
    if (!t.canExtract) return false;
    final s = exState?.status;
    return s != _ExStatus.running && s != _ExStatus.queued;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          _BarBtn(
            label: 'Extract',
            primary: true,
            enabled: _canExtract,
            onTap: onExtract,
          ),
          const SizedBox(width: 8),
          _BarBtn(
            label: 'Delete Archive',
            danger: true,
            enabled: selected != null,
            onTap: onDeleteArchive,
          ),
          const SizedBox(width: 8),
          _BarBtn(
            label: 'Open Folder',
            enabled: selected != null,
            onTap: onOpenFolder,
          ),
          const SizedBox(width: 8),
          _BarBtn(
            label: 'Assign…',
            enabled: selected != null,
            onTap: onAssignPatch,
          ),

          const SizedBox(width: 16),
          Expanded(
            child: Text(
              selected?.archivePath.path ?? 'Select an archive to enable actions',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _BarBtn extends StatefulWidget {
  final String label;
  final bool enabled;
  final bool primary;
  final bool danger;
  final VoidCallback? onTap;
  const _BarBtn({
    required this.label,
    required this.enabled,
    this.primary = false,
    this.danger = false,
    this.onTap,
  });
  @override
  State<_BarBtn> createState() => _BarBtnState();
}

class _BarBtnState extends State<_BarBtn> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    Color bg, border, text;
    if (!widget.enabled) {
      bg = Colors.transparent;
      border = AppColors.border;
      text = AppColors.textMuted;
    } else if (widget.primary) {
      bg = _hovered
          ? AppColors.accentDim
          : AppColors.accent.withValues(alpha: 0.15);
      border = _hovered ? AppColors.accent : AppColors.accentDim;
      text = AppColors.accentLight;
    } else if (widget.danger) {
      bg = _hovered
          ? AppColors.danger.withValues(alpha: 0.15)
          : Colors.transparent;
      border = _hovered ? AppColors.danger : AppColors.border;
      text = _hovered ? AppColors.danger : AppColors.textSecondary;
    } else {
      bg = _hovered ? AppColors.bgHover : Colors.transparent;
      border = _hovered ? AppColors.borderLight : AppColors.border;
      text = _hovered ? AppColors.textPrimary : AppColors.textSecondary;
    }

    return MouseRegion(
      onEnter: (_) => widget.enabled ? setState(() => _hovered = true) : null,
      onExit:  (_) => setState(() => _hovered = false),
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: TapTarget(
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: border),
            borderRadius: AppRadius.borderSm,
          ),
          child: Text(widget.label,
              style: AppText.ui(fontSize: 11, color: text)),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// CONTEXT MENU ROW
// ═══════════════════════════════════════════════════════════════════

class _CtxMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool danger;
  final bool enabled;
  const _CtxMenuRow({
    required this.icon,
    required this.label,
    this.danger = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final color = !enabled
        ? AppColors.textMuted
        : danger
            ? AppColors.danger
            : AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 8),
          Text(label,
              style: AppText.ui(fontSize: 12, color: color)),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// EMPTY STATE
// ═══════════════════════════════════════════════════════════════════

class _EmptyState extends StatelessWidget {
  final bool hasLibrary;
  const _EmptyState({required this.hasLibrary});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.archive_outlined, size: 40, color: AppColors.textMuted),
          const SizedBox(height: 16),
          Text(
            hasLibrary ? 'No archives found in library' : 'Set a library directory in Settings',
            style: AppText.ui(fontSize: 14, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 6),
          Text(
            hasLibrary
                ? 'Place .zip, .rar, .7z or .rpa files in your library folder.'
                : 'Archives will appear here once your library is configured.',
            style: AppText.ui(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
