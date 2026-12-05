part of '../archive_screen.dart';

// ═══════════════════════════════════════════════════════════════════
// ARCHIVE HEADER
// ═══════════════════════════════════════════════════════════════════

class _ArchiveHeader extends StatefulWidget {
  final String query;
  final ArchiveType? typeFilter;
  final bool unmatchedOnly;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<ArchiveType?> onTypeFilter;
  final ValueChanged<bool> onUnmatchedOnly;
  final VoidCallback onRefresh;
  final String cleanUpLabel;
  final VoidCallback onCleanUp;
  final VoidCallback onOrphans;
  final VoidCallback onAddLink;
  final int hiddenCount;
  final bool showHidden;
  final VoidCallback onToggleHidden;

  const _ArchiveHeader({
    required this.query,
    required this.typeFilter,
    required this.unmatchedOnly,
    required this.onQueryChanged,
    required this.onTypeFilter,
    required this.onUnmatchedOnly,
    required this.onRefresh,
    required this.cleanUpLabel,
    required this.onCleanUp,
    required this.onOrphans,
    required this.onAddLink,
    required this.hiddenCount,
    required this.showHidden,
    required this.onToggleHidden,
  });

  @override
  State<_ArchiveHeader> createState() => _ArchiveHeaderState();
}

class _ArchiveHeaderState extends State<_ArchiveHeader> {
  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          // Subtitle
          Expanded(
            child: Text(
              'Archives (.zip, .rar, .7z, .rpa, .rpy)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.ui(
                fontSize: 11,
                color: AppColors.textMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Type filters
          for (final type in [null, ArchiveType.zip, ArchiveType.rar, ArchiveType.sevenZip, ArchiveType.rpa])
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: _Chip(
                label: type == null ? 'All' : type.label,
                active: widget.typeFilter == type,
                onTap: () => widget.onTypeFilter(type),
              ),
            ),

          const SizedBox(width: 8),

          // Unmatched toggle
          _Chip(
            label: 'Unmatched',
            active: widget.unmatchedOnly,
            onTap: () => widget.onUnmatchedOnly(!widget.unmatchedOnly),
          ),

          const SizedBox(width: 12),

          // Search: 190 wide when there's room, narrower on a small window
          // so the buttons beside it always fit.
          Flexible(
            flex: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 190),
              child: SizedBox(
                height: 28,
                child: TextField(
              onChanged: widget.onQueryChanged,
              style: AppText.ui(fontSize: 11, color: AppColors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search archives…',
                hintStyle: AppText.ui(fontSize: 11, color: AppColors.textMuted),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                isDense: true,
                prefixIcon:
                    Icon(Icons.search, size: 13, color: AppColors.textMuted),
              ),
            ),
              ),
            ),
          ),

          const SizedBox(width: 12),

          const _ArchiveSize(),
          const SizedBox(width: 6),
          _HeaderBtn(
            label: widget.cleanUpLabel,
            onTap: widget.onCleanUp,
          ),
          const SizedBox(width: 6),
          if (widget.hiddenCount > 0) ...[
            Tooltip(
              message: widget.showHidden
                  ? 'Back to the other archives'
                  : 'Archives you cleared. Right-click one to show it again',
              child: _HeaderBtn(
                label: widget.showHidden ? 'Done (${widget.hiddenCount} hidden)' : 'Hidden (${widget.hiddenCount})',
                onTap: widget.onToggleHidden,
              ),
            ),
            const SizedBox(width: 6),
          ],
          _HeaderBtn(
            label: 'Add link',
            onTap: widget.onAddLink,
          ),
          const SizedBox(width: 6),
          _HeaderBtn(
            label: 'Orphans',
            onTap: widget.onOrphans,
          ),
          const SizedBox(width: 6),

          // Refresh button
          _HeaderBtn(
            label: 'Refresh',
            onTap: widget.onRefresh,
          ),
        ],
      ),
    );
  }
}


/// Archive's own card size, with the list at its small end.
class _ArchiveSize extends ConsumerWidget {
  const _ArchiveSize();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(settingsProvider.notifier);
    return VpSizeSlider(
      details: ref.watch(settingsProvider.select((s) => s.archiveDetails)),
      width: ref.watch(settingsProvider.select((s) => s.archiveCardWidth)),
      onDetails: notifier.setArchiveDetails,
      onWidth: notifier.setArchiveCardWidth,
      onEnd: notifier.save,
    );
  }
}
