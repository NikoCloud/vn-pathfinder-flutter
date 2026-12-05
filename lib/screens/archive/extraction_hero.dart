part of '../archive_screen.dart';

// ═══════════════════════════════════════════════════════════════════
// EXTRACTION HERO
// ═══════════════════════════════════════════════════════════════════

class _ExtractionHero extends StatelessWidget {
  final MapEntry<String, _ExState>? activeEntry;

  /// The extraction to explain when nothing's running.
  final MapEntry<String, _ExState>? failure;
  final VoidCallback? onCancel;
  const _ExtractionHero({required this.activeEntry, this.failure, this.onCancel});

  @override
  Widget build(BuildContext context) {
    if (activeEntry != null) return _buildActive(activeEntry!);
    return failure == null ? _buildIdle() : _buildFailed(failure!);
  }

  Widget _buildFailed(MapEntry<String, _ExState> entry) {
    final why = entry.value.error ?? 'The extraction stopped.';
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.error_outline, size: 16, color: AppColors.danger),
          const SizedBox(width: 10),
          Flexible(
            child: Tooltip(
              message: why,
              child: Text(
                "Couldn't extract ${p.basename(entry.key)}\n$why",
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.ui(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIdle() {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.unarchive_outlined, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Text(
            'No active extraction — select an archive and press Extract.\nFiles are extracted into a folder next to the archive. The library rescans automatically when done.',
            style: AppText.ui(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildActive(MapEntry<String, _ExState> entry) {
    final ex       = entry.value;
    final fileName = p.basename(entry.key);
    final pct      = (ex.progress * 100);
    final measured = ex.measured;

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Stack(
        children: [
          // Gradient background glow
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.accent.withValues(alpha: 0.08),
                    AppColors.bgCard.withValues(alpha: 0.97),
                    AppColors.bgCard,
                  ],
                  stops: const [0.0, 0.4, 1.0],
                ),
              ),
            ),
          ),

          // Content
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [

                // Left: stats + status lines
                SizedBox(
                  width: 240,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Stats row
                      Row(
                        children: [
                          _ExStat(label: 'Speed',
                              value: measured == null
                                  ? '—'
                                  : '${fmtBytes(measured.speed(ex.elapsed).round())}/s'),
                          const SizedBox(width: 20),
                          _ExStat(label: 'Done',
                              value: measured == null ? '—' : fmtBytes(measured.bytesDone)),
                          const SizedBox(width: 20),
                          _ExStat(label: 'Time left',
                              value: _timeLeft(measured?.timeLeft(ex.elapsed))),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Status lines
                      Text(
                        ex.currentFile != null
                            ? 'Extracting: ${ex.currentFile}'
                            : 'Preparing…',
                        style: AppText.ui(
                            fontSize: 11, color: AppColors.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      if (ex.totalFiles > 0)
                        Text(
                          'File ${ex.filesCompleted} of ${ex.totalFiles}',
                          style: AppText.ui(
                              fontSize: 11, color: AppColors.textMuted),
                        ),
                    ],
                  ),
                ),

                const SizedBox(width: 32),

                // Right: progress bar
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              fileName,
                              style: AppText.ui(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '${pct.toStringAsFixed(1)}%',
                            style: AppText.mono(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accent,
                            ),
                          ),
                          if (onCancel != null) ...[
                            const SizedBox(width: 12),
                            _HeaderBtn(label: 'Cancel', onTap: onCancel!),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Progress bar
                      ClipRRect(
                        borderRadius: AppRadius.borderXl,
                        child: SizedBox(
                          height: 10,
                          child: LinearProgressIndicator(
                            value: ex.progress,
                            backgroundColor:
                                Colors.white.withValues(alpha: 0.06),
                            valueColor: AlwaysStoppedAnimation<Color>(
                                AppColors.accent),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),

                      // Meta
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            ex.totalFiles > 0
                                ? '${ex.filesCompleted} / ${ex.totalFiles} files'
                                : '${ex.filesCompleted} files',
                            style: AppText.mono(
                                fontSize: 11, color: AppColors.textMuted),
                          ),
                          Text(
                            '${pct.toStringAsFixed(0)}% complete',
                            style: AppText.mono(
                                fontSize: 11, color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _timeLeft(Duration? left) {
  if (left == null) return '—';
  final m = left.inMinutes;
  final s = (left.inSeconds % 60).toString().padLeft(2, '0');
  return m >= 60 ? '${left.inHours}h ${m % 60}m' : '$m:$s';
}

class _CleanUpDialog extends StatefulWidget {
  final List<ArchiveItem> archives;
  const _CleanUpDialog({required this.archives});

  @override
  State<_CleanUpDialog> createState() => _CleanUpDialogState();
}

class _CleanUpDialogState extends State<_CleanUpDialog> {
  late final _chosen = {...widget.archives};

  @override
  Widget build(BuildContext context) {
    final total = _chosen.fold<int>(0, (sum, a) => sum + (a.sizeBytes ?? 0));
    return AlertDialog(
      backgroundColor: AppColors.bgCard,
      title: Text('Delete Extracted Archives',
          style: AppText.ui(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
      content: SizedBox(
        width: 480,
        height: 360,
        child: widget.archives.isEmpty
            ? Center(
                child: Text('No extracted archives to clean up.',
                    style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
              )
            : ListView(
                children: [
                  Row(
                    children: [
                      VpButton(
                        label: 'Select all',
                        tone: VpTone.quiet,
                        small: true,
                        onTap: () => setState(() => _chosen.addAll(widget.archives)),
                      ),
                      VpButton(
                        label: 'Select none',
                        tone: VpTone.quiet,
                        small: true,
                        onTap: () => setState(_chosen.clear),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'These games are already extracted. Deleting the archives frees disk space and leaves the games alone.',
                      style: AppText.ui(fontSize: 12, height: 1.4, color: AppColors.textSecondary),
                    ),
                  ),
                  for (final a in widget.archives)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: AppColors.accent,
                      value: _chosen.contains(a),
                      onChanged: (v) => setState(() => v == true ? _chosen.add(a) : _chosen.remove(a)),
                      title: Text(a.name,
                          style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      secondary: Text(fmtBytes(a.sizeBytes ?? 0),
                          style: AppText.mono(fontSize: 11, color: AppColors.textMuted)),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: AppColors.textMuted)),
        ),
        TextButton(
          onPressed: _chosen.isEmpty ? null : () => Navigator.pop(context, _chosen.toList()),
          child: Text(
            'Delete ${_chosen.length} (${fmtBytes(total)})',
            style: TextStyle(color: _chosen.isEmpty ? AppColors.textMuted : AppColors.danger),
          ),
        ),
      ],
    );
  }
}

class _ExStat extends StatelessWidget {
  final String label;
  final String value;
  const _ExStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: AppText.ui(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: AppColors.textMuted)),
        const SizedBox(height: 2),
        Text(value,
            style: AppText.mono(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary)),
      ],
    );
  }
}
