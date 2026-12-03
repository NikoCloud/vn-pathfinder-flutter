import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/game_group.dart';
import '../../models/game_status.dart';
import '../../providers/library_provider.dart';
import '../../providers/notification_provider.dart';
import '../../services/chapters.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../common/kit.dart';
import 'game_actions.dart';

/// Whether [g]'s page shows the Chapters section (#28).
bool showsChapters(GameGroup g, Map<String, String> links) => seriesOf(g, links) != null || looksEpisodic(g);

/// The game page's Chapters section: the series' games, or an offer to
/// split versions that look like separate chapters.
class ChaptersView extends ConsumerWidget {
  final GameGroup group;
  const ChaptersView({super.key, required this.group});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ud = ref.watch(userDataProvider);
    final groups = ref.watch(libraryGroupsProvider);
    final g = group;
    final series = seriesOf(g, ud.seriesLinks);
    final users = ref.read(userDataProvider.notifier);
    final library = ref.read(libraryProvider.notifier);

    if (series == null) {
      final chapters = chaptersIn(g);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'These versions carry different chapter numbers (${chapters.map((c) => 'Chapter $c').join(', ')}). '
            "If each chapter is its own game, split them: each gets its own card, status and play time, and removing "
            "an old version never removes a chapter. If they're updates of one game, leave them.",
            style: AppText.body(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          VpButton(
            label: "They're separate chapters",
            tone: VpTone.quiet,
            small: true,
            onTap: () async {
              users.setChapterGame(g.baseKey, true);
              await library.scan();
              openGame(ref, baseKey: chapterKey(g.baseKey, chapters.last));
              ref.read(notificationProvider.notifier).success('Split into ${chapters.length} chapters');
            },
          ),
        ],
      );
    }

    final games = seriesGames(series, groups, ud.seriesLinks);
    final from = splitFrom(g.baseKey);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final other in games)
          Pressable(
            onTap: other.baseKey == g.baseKey ? null : () => openGame(ref, baseKey: other.baseKey),
            label: other.effectiveTitle,
            radius: AppRadius.borderSm,
            builder: (context, states) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: other.baseKey == g.baseKey
                    ? AppColors.accent.withValues(alpha: 0.10)
                    : states.contains(WidgetState.hovered)
                    ? AppColors.bgHover
                    : Colors.transparent,
                borderRadius: AppRadius.borderSm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      other.effectiveTitle,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(fontWeight: other.baseKey == g.baseKey ? FontWeight.w600 : FontWeight.w400),
                    ),
                  ),
                  if (other.latestVersion?.versionStr case final v? when v.isNotEmpty)
                    Text(fmtVersion(v), style: AppText.meta(color: AppColors.textMuted)),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 90,
                    child: Text(
                      effectiveGameStatus(other, ud).label,
                      textAlign: TextAlign.right,
                      style: AppText.meta(color: AppColors.textMuted),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          "Each chapter is its own game: Play opens this one. A chapter that reads the one before's saves finds them in Ren'Py's AppData folder.",
          style: AppText.meta(color: AppColors.textMuted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            VpButton(label: 'Add a game to this series…', tone: VpTone.quiet, small: true, onTap: () => showSeriesPicker(context, g)),
            if (ud.seriesLinks.containsKey(g.baseKey))
              VpButton(label: 'Take out of the series', tone: VpTone.quiet, small: true, onTap: () => users.linkSeries([g.baseKey], null)),
            if (from != null)
              VpButton(
                label: 'Join the chapters back into one game',
                tone: VpTone.quiet,
                small: true,
                onTap: () async {
                  users.setChapterGame(from, false);
                  await library.scan();
                  openGame(ref, baseKey: from);
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// Picks a game to put in one series with [g]: chapters released as games
/// with different names (Molly's Life 1 and 2).
Future<void> showSeriesPicker(BuildContext context, GameGroup g) =>
    showDialog<void>(context: context, builder: (_) => _SeriesPicker(group: g));

class _SeriesPicker extends ConsumerStatefulWidget {
  final GameGroup group;
  const _SeriesPicker({required this.group});

  @override
  ConsumerState<_SeriesPicker> createState() => _SeriesPickerState();
}

class _SeriesPickerState extends ConsumerState<_SeriesPicker> {
  String _query = '';

  void _link(GameGroup other) {
    final links = ref.read(userDataProvider).seriesLinks;
    final g = widget.group;
    final series = seriesOf(g, links) ?? seriesOf(other, links) ?? g.baseKey;
    ref.read(userDataProvider.notifier).linkSeries([
      if (seriesOf(g, links) == null) g.baseKey,
      if (seriesOf(other, links) == null) other.baseKey,
      // Two series joined: the other's games come along.
      if (seriesOf(other, links) case final s? when s != series)
        for (final x in ref.read(libraryGroupsProvider))
          if (seriesOf(x, links) == s) x.baseKey,
    ], series);
    ref.read(notificationProvider.notifier).success('${other.effectiveTitle} is in the series');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final links = ref.watch(userDataProvider).seriesLinks;
    final g = widget.group;
    final mine = seriesOf(g, links);
    final q = _query.toLowerCase();
    final dev = g.effectiveDeveloper.toLowerCase();
    final games = [
      for (final o in ref.watch(libraryGroupsProvider))
        if (o.baseKey != g.baseKey && o.versions.isNotEmpty && (mine == null || seriesOf(o, links) != mine))
          if (q.isEmpty || o.effectiveTitle.toLowerCase().contains(q)) o,
    ];
    // The same developer's games first: a series usually shares one.
    games.sort((a, b) {
      final da = dev.isNotEmpty && a.effectiveDeveloper.toLowerCase() == dev ? 0 : 1;
      final db = dev.isNotEmpty && b.effectiveDeveloper.toLowerCase() == dev ? 0 : 1;
      return da != db ? da - db : a.effectiveTitle.toLowerCase().compareTo(b.effectiveTitle.toLowerCase());
    });
    return Dialog(
      child: SizedBox(
        width: 460,
        height: 520,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Same series as ${g.effectiveTitle}', style: AppText.heading())),
                  VpIconButton(icon: Icons.close, tooltip: 'Close', onTap: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'For chapters released as separate games. Each stays its own game; the series lists them together.',
                style: AppText.meta(color: AppColors.textMuted),
              ),
              const SizedBox(height: 10),
              VpField(hint: 'Search games', icon: Icons.search, autofocus: true, onChanged: (s) => setState(() => _query = s.trim())),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  children: [
                    for (final o in games)
                      Pressable(
                        onTap: () => _link(o),
                        label: o.effectiveTitle,
                        radius: AppRadius.borderSm,
                        builder: (context, states) => Container(
                          color: states.contains(WidgetState.hovered) ? AppColors.bgHover : Colors.transparent,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                          child: Row(
                            children: [
                              Expanded(child: Text(o.effectiveTitle, overflow: TextOverflow.ellipsis, style: AppText.body())),
                              Text(o.effectiveDeveloper, style: AppText.meta(color: AppColors.textMuted)),
                            ],
                          ),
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
