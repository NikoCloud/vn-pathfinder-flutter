import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/library_local_fetch_provider.dart';
import '../../providers/library_provider.dart';
import '../../theme.dart';
import '../common/kit.dart';

/// Local fetch over the whole library (#48): start, progress, and what it
/// changed with undo. The run goes on if the dialog is closed.
Future<void> showLocalFillDialog(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _LocalFillDialog());

class _LocalFillDialog extends ConsumerStatefulWidget {
  const _LocalFillDialog();

  @override
  ConsumerState<_LocalFillDialog> createState() => _LocalFillDialogState();
}

class _LocalFillDialogState extends ConsumerState<_LocalFillDialog> {
  bool _replace = false;

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(localFillProvider);
    final notifier = ref.read(localFillProvider.notifier);
    final games = LocalFillNotifier.targets(ref.watch(libraryGroupsProvider)).length;
    final open = run.changes.where((c) => !c.undone).length;
    return Dialog(
      child: SizedBox(
        width: 620,
        height: 560,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Fill in from game files', style: AppText.heading())),
                  VpIconButton(icon: Icons.close, tooltip: 'Close', onTap: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                "Runs Local fetch on every Ren'Py game ($games in the library): the name, version and main menu art from "
                "its own files. Nothing goes online. Games already fetched online are skipped, a game it reads nothing from "
                "is left alone, and every change can be undone.",
                style: AppText.ui(fontSize: 12, color: AppColors.textMuted),
              ),
              const SizedBox(height: 4),
              Text(
                'Not ready: shown in development builds only, until Local fetch is trusted to run unattended.',
                style: AppText.ui(fontSize: 11, color: AppColors.warning),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Checkbox(
                    value: _replace,
                    onChanged: run.running ? null : (b) => setState(() => _replace = b ?? false),
                    visualDensity: VisualDensity.compact,
                  ),
                  Expanded(
                    child: Text(
                      'Also replace a title, version or cover a game already has (not on games fetched online)',
                      style: AppText.ui(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                  if (run.running)
                    VpButton(label: run.stopping ? 'Stopping…' : 'Stop', tone: VpTone.quiet, small: true, onTap: run.stopping ? null : notifier.stop)
                  else
                    VpButton(
                      label: 'Start',
                      tone: VpTone.primary,
                      small: true,
                      onTap: games == 0 ? null : () => notifier.start(replace: _replace),
                    ),
                ],
              ),
              if (run.running) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: run.total == 0 ? null : run.done / run.total,
                  minHeight: 3,
                  color: AppColors.accent,
                  backgroundColor: AppColors.bgInput,
                ),
                const SizedBox(height: 4),
                Text('${run.done} of ${run.total} read · ${run.changes.length} filled in · ${run.skipped} skipped (fetched online)', style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      run.changes.isEmpty
                          ? (run.running ? '' : 'No run yet.')
                          : '${run.running ? 'This run' : 'Last run'}: ${run.changes.length} game${run.changes.length == 1 ? '' : 's'} changed'
                                '${run.changes.length == open ? '' : ', ${run.changes.length - open} undone'}',
                      style: AppText.ui(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                  if (!run.running && open > 0) VpButton(label: 'Undo all', tone: VpTone.quiet, small: true, onTap: notifier.undoAll),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView(
                  children: [
                    for (final c in run.changes)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.name,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.ui(fontSize: 12, color: c.undone ? AppColors.textMuted : AppColors.textPrimary),
                              ),
                            ),
                            Text(c.fields.join(', '), style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 70,
                              child: c.undone
                                  ? Text('Undone', textAlign: TextAlign.right, style: AppText.ui(fontSize: 11, color: AppColors.textMuted))
                                  : VpButton(label: 'Undo', tone: VpTone.quiet, small: true, onTap: run.running ? null : () => notifier.undo(c)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
