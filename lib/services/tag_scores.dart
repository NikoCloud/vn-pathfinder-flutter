import 'fetch_merge.dart' show tagKey;

/// How much you seem to like each tag, from your own library (#69). Home
/// orders Feed games and your unplayed games by it; the Feed tab stays in
/// date order.
///
/// A tag's score (0 to about 8) is:
/// - **your games and the ones you watch, 0–5:** 5 × the share of them that
///   have it, a watched game counting [watchedGame] of one you have. So a
///   game you only watch never lifts a tag more than one you have (#84);
/// - **favourite games, up to +1:** the share of your tagged favourites that
///   have it;
/// - **favourite tag, +2:** a tag you starred.
///
/// A game's score is the average of its best [bestCount] tag scores, so it
/// stays on the same scale, a game with few tags isn't punished, and one with
/// 40 tags can't win on volume.
class TagScores {
  static const baseWeight = 5.0;
  static const favouriteWeight = 1.0;

  /// How much a watched game counts, next to one in the library.
  static const watchedGame = 0.5;
  static const starBoost = 2.0;
  static const bestCount = 10;

  /// Library games with at least one tag, and per tag key how many have it.
  final int libraryTotal;
  final Map<String, int> libraryCounts;
  final int favouriteTotal;
  final Map<String, int> favouriteCounts;
  final int watchTotal;
  final Map<String, int> watchCounts;

  /// Starred tag keys.
  final Set<String> starred;

  /// The spelling shown for each key: the most common one in the library.
  final Map<String, String> labels;

  const TagScores._({
    required this.libraryTotal,
    required this.libraryCounts,
    required this.favouriteTotal,
    required this.favouriteCounts,
    required this.watchTotal,
    required this.watchCounts,
    required this.starred,
    required this.labels,
  });

  static const empty = TagScores._(
    libraryTotal: 0,
    libraryCounts: {},
    favouriteTotal: 0,
    favouriteCounts: {},
    watchTotal: 0,
    watchCounts: {},
    starred: {},
    labels: {},
  );

  /// [library] holds each library game's tags (fetched and your own),
  /// [favourites] the tags of your favourites, [watching] those of the games
  /// you watch and don't have, [starredTags] the tags you starred, in any spelling.
  factory TagScores.build({
    required Iterable<Iterable<String>> library,
    Iterable<Iterable<String>> favourites = const [],
    Iterable<Iterable<String>> watching = const [],
    Iterable<String> starredTags = const [],
  }) {
    final spellings = <String, Map<String, int>>{};
    (int, Map<String, int>) count(Iterable<Iterable<String>> games, {bool spell = false}) {
      var total = 0;
      final counts = <String, int>{};
      for (final tags in games) {
        final keys = <String>{};
        for (final raw in tags) {
          final key = tagKey(raw);
          if (key.isEmpty) continue;
          keys.add(key);
          if (spell) {
            final s = spellings.putIfAbsent(key, () => {});
            final t = raw.trim().toLowerCase();
            s[t] = (s[t] ?? 0) + 1;
          }
        }
        if (keys.isEmpty) continue;
        total++;
        for (final k in keys) {
          counts[k] = (counts[k] ?? 0) + 1;
        }
      }
      return (total, counts);
    }

    final (lt, lc) = count(library, spell: true);
    final (ft, fc) = count(favourites);
    final (wt, wc) = count(watching);
    final starred = {for (final t in starredTags) tagKey(t)}..remove('');
    final labels = <String, String>{
      for (final e in spellings.entries)
        e.key: (e.value.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key))).first.key,
    };
    for (final t in starredTags) {
      labels.putIfAbsent(tagKey(t), () => t.trim().toLowerCase());
    }
    return TagScores._(
      libraryTotal: lt,
      libraryCounts: lc,
      favouriteTotal: ft,
      favouriteCounts: fc,
      watchTotal: wt,
      watchCounts: wc,
      starred: starred,
      labels: labels,
    );
  }

  /// One tag's score, in parts. [without] leaves one game out of the shares
  /// (scoring a library game shouldn't count it matching itself): its tag
  /// keys, and whether it's a favourite.
  TagScore score(String key, {Set<String>? without, bool withoutFavourite = false}) {
    final drop = without != null && without.isNotEmpty;
    final lTotal = libraryTotal - (drop ? 1 : 0);
    final lCount = (libraryCounts[key] ?? 0) - (drop && without.contains(key) ? 1 : 0);
    final fDrop = drop && withoutFavourite;
    final fTotal = favouriteTotal - (fDrop ? 1 : 0);
    final fCount = (favouriteCounts[key] ?? 0) - (fDrop && without.contains(key) ? 1 : 0);
    final all = lTotal + watchedGame * watchTotal;
    double share(num n, num total) => total <= 0 ? 0 : (n / total).clamp(0.0, 1.0);
    return TagScore(
      key: key,
      label: labels[key] ?? key,
      games: libraryCounts[key] ?? 0,
      base: baseWeight * share(lCount, all),
      favourite: favouriteWeight * share(fCount, fTotal),
      watching: baseWeight * share(watchedGame * (watchCounts[key] ?? 0), all),
      star: starred.contains(key) ? starBoost : 0,
    );
  }

  /// A game's score and the tags behind it, best first.
  GameScore game(Iterable<String> tags, {bool leaveOut = false, bool favourite = false}) {
    final keys = {for (final t in tags) tagKey(t)}..remove('');
    if (keys.isEmpty) return const GameScore(0, []);
    final scores = [
      for (final k in keys) score(k, without: leaveOut ? keys : null, withoutFavourite: leaveOut && favourite),
    ]..sort((a, b) => b.total.compareTo(a.total));
    final best = scores.take(bestCount).toList();
    return GameScore(best.fold<double>(0, (s, t) => s + t.total) / best.length, best);
  }

  /// Every tag in the library or starred, best first.
  List<TagScore> all() {
    final keys = {...libraryCounts.keys, ...starred};
    return [for (final k in keys) score(k)]..sort((a, b) => b.total.compareTo(a.total));
  }
}

class TagScore {
  final String key;
  final String label;

  /// Library games that have it.
  final int games;
  /// The part of the 0–5 from library games, and from watched ones.
  final double base;
  final double watching;
  final double favourite;
  final double star;
  const TagScore({
    required this.key,
    required this.label,
    required this.games,
    required this.base,
    required this.favourite,
    required this.watching,
    required this.star,
  });

  double get total => base + favourite + watching + star;
  bool get starred => star > 0;
}

class GameScore {
  final double value;

  /// The tags counted, best first.
  final List<TagScore> tags;
  const GameScore(this.value, this.tags);

  /// "Matches: ★ corruption, male protagonist, netorare": the best three
  /// that count for something.
  String? reason({int count = 3}) {
    final shown = tags.where((t) => t.total >= 0.5).take(count).toList();
    if (shown.isEmpty) return null;
    return 'Matches: ${shown.map((t) => t.starred ? '★ ${t.label}' : t.label).join(', ')}';
  }
}

/// [items] ordered by score, best first; equal scores keep their order (the
/// Feed's date order).
List<T> rankByScore<T>(List<T> items, double Function(T) score) {
  final indexed = [for (final (i, item) in items.indexed) (i, item, score(item))];
  indexed.sort((a, b) => b.$3 != a.$3 ? b.$3.compareTo(a.$3) : a.$1.compareTo(b.$1));
  return [for (final e in indexed) e.$2];
}
