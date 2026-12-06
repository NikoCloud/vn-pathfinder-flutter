import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/library_local_fetch_provider.dart';
import '../../providers/library_provider.dart';
import '../../theme.dart';
import '../common/kit.dart';

/// Local fetch over the whole library (#48): start it now or when the next
/// game is played, its progress, and what it changed with undo. The run goes
/// on if the dialog is closed.
Future<void> showLocalFillDialog(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _LocalFillDialog());

class _LocalFillDialog extends ConsumerStatefulWidget {
  const _LocalFillDialog();

  @override
  ConsumerState<_LocalFillDialog> createState() => _LocalFillDialogState();
}

class _LocalFillDialogState extends ConsumerState<_LocalFillDialog> {
  bool _replace = false;
  bool _again = false;

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(localFillProvider);
    final notifier = ref.read(localFillProvider.notifier);
    final groups = ref.watch(libraryGroupsProvider);
    final games = LocalFillNotifier.targets(groups).length;
    final unread = LocalFillNotifier.unread(groups).length;
    final todo = _again ? games : unread;
    final idle = !run.running && !run.scheduled;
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
                "Reads each Ren'Py game's own files for its name, version and main menu art. Nothing goes online. "
                "What it finds is kept apart, in the Game files layer: it never changes what an online fetch or your own "
                "edits put there, and shows only where those have nothing, unless you change the View in the ⋯ menu. "
                "Every change can be undone.",
                style: AppText.ui(fontSize: 12, color: AppColors.textMuted),
              ),
              const SizedBox(height: 6),
              Text(
                unread == games
                    ? 'The first run reads all $games games and can take several minutes on a big library. You can keep '
                        'using the app meanwhile, though it may be slower. After that, only new games are read.'
                    : '$unread of $games games are new since the last run. Only those are read, unless Ignore cache is ticked.',
                style: AppText.ui(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                'Not ready: shown in development builds only, until Local fetch is trusted to run unattended.',
                style: AppText.ui(fontSize: 11, color: AppColors.warning),
              ),
              const SizedBox(height: 12),
              _Check(
                value: _replace,
                enabled: idle,
                label: 'Also replace what an earlier run read from the game files',
                onChanged: (b) => setState(() => _replace = b),
              ),
              const SizedBox(height: 8),
              if (run.running)
                Row(children: [
                  const Spacer(),
                  VpButton(label: run.stopping ? 'Stopping…' : 'Stop', tone: VpTone.quiet, small: true, onTap: run.stopping ? null : notifier.stop),
                ])
              else if (run.scheduled)
                Row(children: [
                  Expanded(
                    child: Text(
                      'Waiting for your next game: it starts a minute after the game opens.',
                      style: AppText.ui(fontSize: 12, color: AppColors.accent),
                    ),
                  ),
                  VpButton(label: "Don't wait", tone: VpTone.quiet, small: true, onTap: notifier.cancelSchedule),
                ])
              else
                Row(children: [
                  const Spacer(),
                  VpButton(label: 'Cancel', tone: VpTone.quiet, small: true, onTap: () => Navigator.pop(context)),
                  const SizedBox(width: 8),
                  VpButton(
                    label: 'When I next play a game',
                    small: true,
                    onTap: todo == 0
                        ? null
                        : () {
                            notifier.schedule(replace: _replace, again: _again);
                            Navigator.pop(context);
                          },
                  ),
                  const SizedBox(width: 8),
                  VpButton(
                    label: 'Start now',
                    tone: VpTone.primary,
                    small: true,
                    onTap: todo == 0
                        ? null
                        : () {
                            // Runs on with the window closed; the toolbar chip shows it.
                            notifier.start(replace: _replace, again: _again);
                            Navigator.pop(context);
                          },
                  ),
                ]),
              // Under the buttons: unticked reads only games no run has read.
              if (idle)
                Align(
                  alignment: Alignment.centerRight,
                  child: _Check(
                    value: _again,
                    enabled: true,
                    label: 'Ignore cache: read all $games games again',
                    onChanged: (b) => setState(() => _again = b),
                    shrink: true,
                  ),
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
                Text(
                  '${run.done} of ${run.total} read · ${run.changes.length} filled in'
                  '${run.timedOut.isEmpty ? '' : ' · ${run.timedOut.length} too slow'}',
                  style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
                ),
              ],
              if (run.timedOut.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Took too long to read, fill these in by hand (Fetch Metadata → Local): ${run.timedOut.join(', ')}',
                  style: AppText.ui(fontSize: 11, color: AppColors.warning),
                ),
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

class _Check extends StatelessWidget {
  final bool value;
  final bool enabled;
  final String label;
  final ValueChanged<bool> onChanged;

  /// As wide as its label, not the whole row.
  final bool shrink;
  const _Check({required this.value, required this.enabled, required this.label, required this.onChanged, this.shrink = false});

  @override
  Widget build(BuildContext context) {
    final text = Text(label, style: AppText.ui(fontSize: 12, color: AppColors.textSecondary));
    return Row(
      mainAxisSize: shrink ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Checkbox(value: value, onChanged: enabled ? (b) => onChanged(b ?? false) : null, visualDensity: VisualDensity.compact),
        if (shrink) text else Expanded(child: text),
      ],
    );
  }
}
