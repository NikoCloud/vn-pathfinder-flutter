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

  // Watched games are Feed games (by title key): their tags come from the
  // Feed, or from the library when one is installed.
  final watchTags = <String, Set<String>>{};
  if (ud.watching.isNotEmpty) {
    for (final item in items) {
      final key = feedTitleKey(item.title);
      if (ud.watching.contains(key)) watchTags.putIfAbsent(key, () => {}).addAll(item.tags);
    }
    for (final g in groups) {
      final key = feedTitleKey(g.effectiveTitle);
      if (ud.watching.contains(key)) watchTags.putIfAbsent(key, () => {}).addAll(groupTags(g, ud));
    }
  }

  return TagScores.build(
    library: [for (final g in groups) groupTags(g, ud)],
    favourites: [for (final g in groups) if (ud.favorites.contains(g.baseKey)) groupTags(g, ud)],
    watching: watchTags.values,
    starredTags: starred,
  );
});
