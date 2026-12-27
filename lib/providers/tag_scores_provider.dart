import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/feed_item.dart';
import '../services/tag_scores.dart';
import 'feed_provider.dart';
import 'filter_provider.dart' show groupTags;
import 'library_provider.dart';
import 'settings_provider.dart';

/// Tag scores from the library, favourites, watched games and starred tags
/// (#69). Library tags are fetched tags plus your own.
final tagScoresProvider = Provider<TagScores>((ref) {
  final groups = ref.watch(libraryGroupsProvider).where((g) => g.versions.isNotEmpty).toList();
  final ud = ref.watch(userDataProvider);
  final starred = ref.watch(settingsProvider.select((s) => s.favoriteTags));
  final items = ref.watch(feedProvider.select((f) => f.items));

  // Watched games are Feed games (by title key), with the Feed's tags. One
  // you have by now counts as a library game, and only as that (#84).
  final watchTags = <String, Set<String>>{};
  final watched = ud.watching.difference({for (final g in groups) feedTitleKey(g.effectiveTitle)});
  if (watched.isNotEmpty) {
    for (final item in items) {
      final key = feedTitleKey(item.title);
      if (watched.contains(key)) watchTags.putIfAbsent(key, () => {}).addAll(item.tags);
    }
  }

  return TagScores.build(
    library: [for (final g in groups) groupTags(g, ud)],
    favourites: [for (final g in groups) if (ud.favorites.contains(g.baseKey)) groupTags(g, ud)],
    watching: watchTags.values,
    starredTags: starred,
  );
});
