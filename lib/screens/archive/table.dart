part of '../archive_screen.dart';

// ═══════════════════════════════════════════════════════════════════
// TABLE
// ═══════════════════════════════════════════════════════════════════

class _TableHeader extends StatelessWidget {
  final _SortKey sortKey;
  final _SortDir sortDir;
  final ValueChanged<_SortKey> onSort;

  const _TableHeader({
    required this.sortKey,
    required this.sortDir,
    required this.onSort,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 0),
      decoration: BoxDecoration(
        color: AppColors.bgSecondary,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          // Left border placeholder
          const SizedBox(width: 3),
          _TH('Name',     _SortKey.name,     flex: 4, sortKey: sortKey, sortDir: sortDir, onSort: onSort),
          _TH('Size',     _SortKey.size,     width: 80, sortKey: sortKey, sortDir: sortDir, onSort: onSort),
          _TH('Type',     _SortKey.type,     width: 70, sortKey: sortKey, sortDir: sortDir, onSort: onSort),
          _TH('Modified', _SortKey.modified, width: 100, sortKey: sortKey, sortDir: sortDir, onSort: onSort),
          _TH('Status',   _SortKey.status,   width: 130, sortKey: sortKey, sortDir: sortDir, onSort: onSort),
        ],
      ),
    );
  }
}

class _TH extends StatefulWidget {
  final String label;
  final _SortKey key_;
  final double? width;
  final int flex;
  final _SortKey sortKey;
  final _SortDir sortDir;
  final ValueChanged<_SortKey> onSort;

  const _TH(this.label, this.key_, {
    this.width,
    this.flex = 1,
    required this.sortKey,
    required this.sortDir,
    required this.onSort,
  });

  @override
  State<_TH> createState() => _THState();
}

class _THState extends State<_TH> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final isActive = widget.sortKey == widget.key_;
    final color = isActive ? AppColors.accent : (_hovered ? AppColors.textPrimary : AppColors.textMuted);
    final child = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit:  (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: () => widget.onSort(widget.key_),
        child: Container(
          color: _hovered ? AppColors.bgHover : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Text(
                widget.label,
                style: AppText.ui(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: color,
                ),
              ),
              if (isActive) ...[
                const SizedBox(width: 3),
                Text(
                  widget.sortDir == _SortDir.asc ? '↑' : '↓',
                  style: TextStyle(fontSize: 11, color: AppColors.accent),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return widget.width != null
        ? SizedBox(width: widget.width, child: child)
        : Expanded(flex: widget.flex, child: child);
  }
}

// ── Archive Row ───────────────────────────────────────────────────

class _ArchiveRow extends StatefulWidget {
  final ArchiveItem item;
  /// The library game this archive belongs to, shown beside the file name.
  final String? gameName;
  final _ExState exState;
  final bool isSelected;
  final bool isExtracted;
  final VoidCallback onTap;
  final void Function(Offset) onRightClick;

  const _ArchiveRow({
    required this.item,
    this.gameName,
    required this.exState,
    required this.isSelected,
    required this.isExtracted,
    required this.onTap,
    required this.onRightClick,
  });

  @override
  State<_ArchiveRow> createState() => _ArchiveRowState();
}

class _ArchiveRowState extends State<_ArchiveRow> {
  bool _hovered = false;

  Color get _leftBorder {
    if (widget.isSelected) return AppColors.accent;
    if (widget.isExtracted) return AppColors.accentDim;
    return Colors.transparent;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final ex   = widget.exState;

    return TapTarget(
      onTap: widget.onTap,
      onSecondaryTapDown: (d) => widget.onRightClick(d.globalPosition),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit:  (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          decoration: BoxDecoration(
            color: widget.isSelected
                ? AppColors.bgActive
                : _hovered
                    ? AppColors.bgHover
                    : Colors.transparent,
            border: Border(
              left: BorderSide(color: _leftBorder, width: 3),
              bottom: BorderSide(color: AppColors.border, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              // Name
              Expanded(
                flex: 4,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, right: 8),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: item.name),
                      if (widget.gameName != null)
                        TextSpan(
                          text: '   ${widget.gameName}',
                          style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
                        ),
                    ]),
                    style: AppText.ui(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),

              // Size
              SizedBox(
                width: 80,
                child: Text(
                  item.sizeBytes != null ? fmtBytes(item.sizeBytes!) : '—',
                  style: AppText.ui(
                      fontSize: 11, color: AppColors.textSecondary),
                ),
              ),

              // Type badge
              SizedBox(
                width: 70,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _TypeBadge(type: item.type),
                ),
              ),

              // Modified
              SizedBox(
                width: 100,
                child: Text(
                  item.modTime.length >= 10
                      ? item.modTime.substring(0, 10)
                      : '—',
                  style: AppText.ui(
                      fontSize: 11, color: AppColors.textMuted),
                ),
              ),

              // Status
              SizedBox(
                width: 130,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: _StatusBadge(
                    isExtracted: widget.isExtracted,
                    exState: ex,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Type Badge ────────────────────────────────────────────────────

class _TypeBadge extends StatelessWidget {
  final ArchiveType type;
  const _TypeBadge({required this.type});

  Color get _bg => switch (type) {
    ArchiveType.zip => AppColors.statusUpdated.withValues(alpha: 0.15),
    ArchiveType.rar || ArchiveType.sevenZip => AppColors.statusSkimmed.withValues(alpha: 0.15),
    ArchiveType.rpa => AppColors.accent.withValues(alpha: 0.15),
    ArchiveType.rpy || ArchiveType.py => AppColors.accent.withValues(alpha: 0.15),
    _ => AppColors.bgHover,
  };

  Color get _fg => switch (type) {
    ArchiveType.zip => AppColors.statusUpdated,
    ArchiveType.rar || ArchiveType.sevenZip => AppColors.statusSkimmed,
    ArchiveType.rpa => AppColors.accentLight,
    ArchiveType.rpy || ArchiveType.py => AppColors.accentLight,
    _ => AppColors.textMuted,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Text(
        type.label.toUpperCase(),
        style: AppText.ui(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: _fg,
        ),
      ),
    );
  }
}

// ── Status Badge ──────────────────────────────────────────────────

class _StatusBadge extends StatelessWidget {
  final bool isExtracted;
  final _ExState exState;
  const _StatusBadge({required this.isExtracted, required this.exState});

  @override
  Widget build(BuildContext context) {
    // Override display based on live extraction state
    if (exState.status == _ExStatus.running) {
      return Row(
        children: [
          SizedBox(
            width: 8,
            height: 8,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(width: 6),
          Text('Extracting…',
              style: AppText.ui(fontSize: 11, color: AppColors.accent)),
        ],
      );
    }
    if (exState.status == _ExStatus.queued) {
      return Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.warning,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text('Queued',
              style: AppText.ui(
                  fontSize: 11, color: AppColors.warning)),
        ],
      );
    }
    if (exState.status == _ExStatus.failed) {
      return Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.danger,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Tooltip(
              message: exState.error ?? '',
              child: Text('Failed',
                  style: AppText.ui(
                      fontSize: 11, color: AppColors.danger),
                  overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      );
    }
    if (isExtracted) {
      return Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.accent,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.5),
                  blurRadius: 6,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text('Extracted',
              style: AppText.ui(
                  fontSize: 11, color: AppColors.accentLight)),
        ],
      );
    }
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: AppColors.textMuted.withValues(alpha: 0.5),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text('Not extracted',
            style: AppText.ui(
                fontSize: 11, color: AppColors.textMuted)),
      ],
    );
  }
}
