import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/game_group.dart';
import '../../providers/library_provider.dart';
import '../../providers/play_tracker_provider.dart';
import '../../providers/update_provider.dart';
import '../../services/game_detect.dart';
import '../../services/read_progress.dart';
import '../../services/version_records.dart' show recordPath;
import '../../theme.dart';
import 'package:intl/intl.dart';

import '../../utils/formatters.dart';
import 'game_actions.dart' show ageText;

/// Progress and completion for a game's newest Ren'Py version (#55). Read
/// again when its counts change (a new record) and when the game stops.
final readProgressProvider = FutureProvider.family<ReadProgress?, GameGroup>((ref, g) {
  ref.watch(userDataProvider.select((u) => u.versionStats[g.baseKey]));
  ref.watch(isGameRunningProvider(g.baseKey));
  final v = g.versions.reversed.where((v) => v.engine == null || v.engine == GameEngine.renpy).firstOrNull;
  if (v == null) return Future.value(null);
  final record = recordPath(g.baseKey, v.versionStr);
  if (!File(record).existsSync()) return Future.value(null);
  final folders = <String>{
    for (final x in g.versions) ...[x.localSaveDir.path, ?x.appdataSaveDir?.path],
  }.toList();
  return Isolate.run(() => versionProgress(recordFile: record, saveFolders: folders));
});

/// The game page's "Your progress".
class ReadProgressView extends ConsumerWidget {
  final GameGroup group;
  final ReadProgress progress;
  const ReadProgressView({super.key, required this.group, required this.progress});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = progress;
    final update = ref.watch(availableUpdatesProvider)[group.baseKey];
    final version = fmtVersion(r.version);
    final far = r.furthest ?? r.progress;
    final showFurthest = r.furthest != null && r.progress != null && (r.furthest! - r.progress!) > 0.05;
    String fmtCount(int n) => NumberFormat.decimalPattern().format(n);
    String pct(double v) => '${(v * 100).floor()}%';
    String? verdict() {
      if (update == null || far == null) return null;
      return far >= 0.95
          ? "${fmtVersion(update.version)} is out, and you've reached the end of $version: time to update."
          : "${fmtVersion(update.version)} is out. You're ${pct(far)} through $version, so you can keep playing first.";
    }

    final v = verdict();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 28,
          runSpacing: 14,
          children: [
            _Measure(
              label: 'Progress',
              value: r.progress,
              big: r.progress == null ? 'No save' : pct(r.progress!),
              detail: r.progress == null
                  ? 'No saves yet'
                  : 'Latest save, in ${r.scene}${r.savedAt == null ? '' : ' · ${ageText(r.savedAt!)} ago'}',
            ),
            if (showFurthest) _Measure(label: 'Furthest save', value: r.furthest!, big: pct(r.furthest!), detail: 'In ${r.furthestScene}'),
            _Measure(
              label: 'Read',
              value: r.completion,
              big: pct(r.completion),
              detail: '${fmtCount(r.read)} of ${fmtCount(r.total)} lines in $version · ${fmtCount(r.left)} left',
            ),
          ],
        ),
        if (v != null) ...[const SizedBox(height: 10), Text(v, style: AppText.body(color: AppColors.textPrimary))],
        const SizedBox(height: 8),
        Text(
          r.notLinear
              ? "You've read far more than your saves' place in the script, so this game doesn't run in one line "
                    '(a sandbox, or routes): progress may not say much here. Read counts every route you\'ve played.'
              : "Progress is where a save is in the script's order. Read counts every line you've ever seen, across "
                    'routes and replays, so a game with routes can be finished at 100% progress and half read.',
          style: AppText.meta(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

class _Measure extends StatelessWidget {
  final String label;
  final double? value;
  final String big;
  final String detail;
  const _Measure({required this.label, required this.value, required this.big, required this.detail});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 230,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.meta(color: AppColors.textMuted)),
          Text(big, style: AppText.display(fontSize: 30, height: 1.15, color: AppColors.textBright)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(3)),
            child: LinearProgressIndicator(value: value ?? 0, minHeight: 5, color: AppColors.accent, backgroundColor: AppColors.bgHover),
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppText.meta(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
