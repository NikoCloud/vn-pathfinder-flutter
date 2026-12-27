import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../models/game_status.dart';
import '../models/library_stats.dart';
import '../models/user_data.dart';
import '../providers/library_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/tag_scores_provider.dart';
import '../services/tag_scores.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import '../widgets/common/kit.dart';
import '../widgets/game/screenshot_gallery.dart' show showScreenshotManager;
import '../widgets/common/status_menu.dart';

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ud = ref.watch(userDataProvider);
    final stats = LibraryStats.from(ref.watch(libraryGroupsProvider), ud);
    if (stats.games == 0) {
      return Center(child: Text('No games in the library yet.', style: AppText.body(color: AppColors.textMuted)));
    }

    final status = [for (final s in GameStatus.values) if ((stats.byStatus[s] ?? 0) > 0) s];
    final peak = status.map((s) => stats.byStatus[s]!).reduce((a, b) => a > b ? a : b);
    final engines = stats.byEngine.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    final byStatus = _Panel(
      title: 'By status',
      note: '${stats.games} games',
      child: Column(
        children: [
          for (final s in status)
            _Meter(
              leading: Icon(statusIcon(s), size: 15, color: statusColor(s)),
              label: s.label,
              value: stats.byStatus[s]!,
              peak: peak,
            ),
        ],
      ),
    );
    final byEngine = _Panel(
      title: 'By engine',
      note: '${engines.length} engine${engines.length == 1 ? '' : 's'}',
      child: Column(
        children: [
          for (final e in engines) _Meter(label: e.key, value: e.value, peak: engines.first.value),
        ],
      ),
    );
    final played = _Panel(
      title: 'Most played',
      note: 'All time',
      empty: stats.mostPlayed.isEmpty ? 'Play a game from the app to see it here.' : null,
      child: Column(
        children: [for (final g in stats.mostPlayed.take(5)) _Line(left: g.title, right: fmtTime(g.seconds))],
      ),
    );
    final developers = _Panel(
      title: 'Top developers',
      note: 'By time played',
      empty: stats.topDevelopers.isEmpty ? 'Fetch metadata to see developers here.' : null,
      child: Column(
        children: [
          for (final d in stats.topDevelopers.take(5))
            _Line(
              left: d.developer,
              right: '${d.games} game${d.games == 1 ? '' : 's'}${d.seconds > 0 ? ' · ${fmtTime(d.seconds)}' : ''}',
            ),
        ],
      ),
    );

    return LayoutBuilder(builder: (context, constraints) {
      final columns = constraints.maxWidth > 860;
      Widget pair(Widget a, Widget b) => columns
          ? IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [Expanded(child: a), const SizedBox(width: 16), Expanded(child: b)],
              ),
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 16), b]);

      return ListView(
        padding: const EdgeInsets.fromLTRB(AppLayout.gutter, 18, AppLayout.gutter, 90),
        children: [
          Row(children: [
            Expanded(child: Text('Stats', style: AppText.display(fontSize: 32, height: 1.1, color: AppColors.textBright))),
            VpButton(
              label: 'Screenshots',
              icon: Icons.photo_library_outlined,
              tone: VpTone.secondary,
              small: true,
              onTap: () => showScreenshotManager(context),
            ),
          ]),
          const SizedBox(height: 16),
          Row(
            children: [
              for (final (i, tile) in [
                ('${stats.games}', 'Games'),
                ('${stats.versions}', 'Versions installed'),
                ('${stats.gamesPlayed}', 'Games played'),
                (stats.totalSeconds > 0 ? fmtTime(stats.totalSeconds) : '0m', 'Time played'),
              ].indexed) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: _Tile(value: tile.$1, label: tile.$2)),
              ],
            ],
          ),
          const SizedBox(height: 16),
          _WeeklyChart(sessions: ud.sessions),
          const SizedBox(height: 16),
          pair(byStatus, played),
          const SizedBox(height: 16),
          pair(developers, byEngine),
          const SizedBox(height: 16),
          const TagScoresPanel(),
        ],
      );
    });
  }
}

class _Tile extends StatelessWidget {
  final String value;
  final String label;
  const _Tile({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return VpCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AppText.display(fontSize: 34, height: 40 / 34, color: AppColors.textBright)),
          Text(label, style: AppText.body(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final String title;
  final String note;
  final Widget child;
  final String? empty;
  const _Panel({required this.title, required this.note, required this.child, this.empty});

  @override
  Widget build(BuildContext context) {
    return VpCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppText.heading()),
          Text(note, style: AppText.meta(color: AppColors.textMuted)),
          const SizedBox(height: 12),
          if (empty != null) Text(empty!, style: AppText.body(color: AppColors.textMuted)) else child,
        ],
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  final Widget? leading;
  final String label;
  final int value;
  final int peak;
  const _Meter({this.leading, required this.label, required this.value, required this.peak});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          SizedBox(
            width: 124,
            child: Row(
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: 6)],
                Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(color: AppColors.textSecondary))),
              ],
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: (value / peak).clamp(0.01, 1.0),
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(color: AppColors.chart, borderRadius: AppRadius.borderXs),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 34,
            child: Text('$value', textAlign: TextAlign.right, style: AppText.data(color: AppColors.textPrimary)),
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final String left;
  final String right;
  const _Line({required this.left, required this.right});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(left, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body())),
          const SizedBox(width: 12),
          Text(right, style: AppText.data(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _WeeklyChart extends StatelessWidget {
  final List<PlaySession> sessions;
  const _WeeklyChart({required this.sessions});

  @override
  Widget build(BuildContext context) {
    final weeks = weeklyPlay(sessions, DateTime.now());
    final hours = [for (final w in weeks) w.seconds / 3600];
    final top = hours.fold<double>(0, (a, b) => a > b ? a : b);
    final ceiling = top <= 0 ? 1.0 : (top / 4).ceil() * 4.0;
    final format = DateFormat('MMM d');

    return _Panel(
      title: 'Play time by week',
      note: 'The last 12 weeks',
      empty: top <= 0 ? 'Sessions you play from the app show up here, starting now. Earlier play time was only kept as totals.' : null,
      child: Semantics(
        label: 'Play time per week over twelve weeks, up to ${top.toStringAsFixed(1)} hours',
        child: SizedBox(
          height: 170,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 32,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${ceiling.round()}h', style: AppText.caption()),
                      Text('${(ceiling / 2).round()}h', style: AppText.caption()),
                      Text('0h', style: AppText.caption()),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < weeks.length; i++)
                      Expanded(
                        child: Tooltip(
                          message: 'Week of ${format.format(weeks[i].start)}: ${weeks[i].seconds == 0 ? 'nothing' : fmtTime(weeks[i].seconds)}',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: FractionallySizedBox(
                                    heightFactor: (hours[i] / ceiling).clamp(0.0, 1.0),
                                    widthFactor: 0.56,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: AppColors.chart,
                                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Container(height: 1, color: AppColors.border),
                              SizedBox(
                                height: 19,
                                child: i % 3 == 0
                                    ? Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(format.format(weeks[i].start),
                                            maxLines: 1,
                                            overflow: TextOverflow.visible,
                                            softWrap: false,
                                            style: AppText.caption()),
                                      )
                                    : null,
                              ),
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


/// Each tag's score in parts, so it's visible why Home orders games the way
/// it does (#69). Also where favourite tags are managed.
class TagScoresPanel extends ConsumerStatefulWidget {
  const TagScoresPanel({super.key});

  @override
  ConsumerState<TagScoresPanel> createState() => _TagScoresPanelState();
}

enum _TagSort { tag, games, base, favourite, watching, total }

class _TagScoresPanelState extends ConsumerState<TagScoresPanel> {
  _TagSort _sort = _TagSort.total;
  bool _descending = true;
  bool _all = false;
  String _query = '';

  static const _shown = 20;

  void _sortBy(_TagSort s) => setState(() {
        if (_sort == s) {
          _descending = !_descending;
        } else {
          _sort = s;
          _descending = s != _TagSort.tag;
        }
      });

  @override
  Widget build(BuildContext context) {
    final scores = ref.watch(tagScoresProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final query = _query.trim().toLowerCase();
    final tags = scores.all().where((t) => query.isEmpty || t.label.contains(query)).toList();
    int compare(TagScore a, TagScore b) => switch (_sort) {
          _TagSort.tag => a.label.compareTo(b.label),
          _TagSort.games => a.games.compareTo(b.games),
          _TagSort.base => a.base.compareTo(b.base),
          _TagSort.favourite => a.favourite.compareTo(b.favourite),
          _TagSort.watching => a.watching.compareTo(b.watching),
          _TagSort.total => a.total.compareTo(b.total),
        };
    tags.sort((a, b) => _descending ? compare(b, a) : compare(a, b));
    final starred = scores.all().where((t) => t.starred).toList()..sort((a, b) => a.label.compareTo(b.label));
    final visible = _all || query.isNotEmpty ? tags : tags.take(_shown).toList();

    Widget head(String label, _TagSort sort, {bool number = true}) {
      final on = _sort == sort;
      final text = Text(
        on ? '$label ${_descending ? '↓' : '↑'}' : label,
        style: AppText.meta(color: on ? AppColors.textPrimary : AppColors.textMuted),
      );
      return Pressable(
        onTap: () => _sortBy(sort),
        label: 'Sort by $label',
        radius: AppRadius.borderXs,
        builder: (context, states) => Align(alignment: number ? Alignment.centerRight : Alignment.centerLeft, child: text),
      );
    }

    Widget num(double v) => Align(
          alignment: Alignment.centerRight,
          child: Text(v == 0 ? '–' : v.toStringAsFixed(2), style: AppText.data(color: AppColors.textSecondary)),
        );

    Widget row(List<Widget> cells) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 22, child: cells[0]),
            Expanded(flex: 4, child: cells[1]),
            for (final c in cells.skip(2)) Expanded(flex: 2, child: c),
          ]),
        );

    return _Panel(
      title: 'Tag scores',
      note: 'How Home ranks Feed games and games ready to play: 0–5 for the share of your tagged games and '
          'the ones you watch (Base + Watching; a watched game counts half) '
          '+ favourite games (up to 1) + 2 for a starred tag. '
          'A game scores the average of its best ${TagScores.bestCount} tags.',
      empty: scores.libraryTotal == 0 && starred.isEmpty ? 'Fetch metadata or add tags to your games to see scores here.' : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Favourite tags', style: AppText.body(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          if (starred.isEmpty)
            Text('None yet. Star a tag here, on a game page or in the Feed filter.', style: AppText.meta(color: AppColors.textMuted))
          else
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final t in starred) VpTag(label: t.label, favourite: true, onFavourite: () => notifier.toggleFavoriteTag(t.label)),
            ]),
          const SizedBox(height: 14),
          VpField(hint: 'Find a tag', icon: Icons.search, onChanged: (v) => setState(() => _query = v)),
          const SizedBox(height: 10),
          row([
            const SizedBox.shrink(),
            head('Tag', _TagSort.tag, number: false),
            head('Games', _TagSort.games),
            head('Base', _TagSort.base),
            head('Favourites', _TagSort.favourite),
            head('Watching', _TagSort.watching),
            const Align(alignment: Alignment.centerRight, child: SizedBox.shrink()),
            head('Total', _TagSort.total),
          ]),
          Divider(height: 8, color: AppColors.border),
          for (final t in visible)
            row([
              VpStar(on: t.starred, label: t.label, onTap: () => notifier.toggleFavoriteTag(t.label)),
              Text(t.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body()),
              Align(alignment: Alignment.centerRight, child: Text('${t.games}', style: AppText.data(color: AppColors.textSecondary))),
              num(t.base),
              num(t.favourite),
              num(t.watching),
              Align(
                alignment: Alignment.centerRight,
                child: Text(t.starred ? '+2' : '', style: AppText.data(color: VpStar.gold)),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Text(t.total.toStringAsFixed(2), style: AppText.data(color: AppColors.textPrimary)),
              ),
            ]),
          if (query.isEmpty && tags.length > _shown) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: VpButton(
                label: _all ? 'Show top $_shown' : 'Show all ${tags.length}',
                tone: VpTone.quiet,
                small: true,
                onTap: () => setState(() => _all = !_all),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
