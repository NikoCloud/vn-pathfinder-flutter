import '../services/fetch_merge.dart' show tagKey;
import 'feed_item.dart';

/// A game's card on the Feed: the newest version of it, from the site that
/// posted that version first.
class FeedCardItem {
  final RawFeedItem item;

  /// The same version on other sites, in the order they posted it.
  final List<RawFeedItem> also;

  const FeedCardItem(this.item, [this.also = const []]);
}

/// What makes two posts the same game: the title and the developer (#89). The
/// title keeps its numbers, so a sequel isn't its first game. Empty when a
/// title has nothing to compare. [developer] stands in for a missing one, as
/// a [tagKey].
String feedGameKey(RawFeedItem item, {String? developer}) {
  final title = _titleKey(item);
  return title.isEmpty ? '' : '$title|${developer ?? _makerKey(item)}';
}

// Worked out once per post: the Feed is rebuilt on every filter and refresh.
final _titleKeys = Expando<String>(), _makerKeys = Expando<String>();
final _brackets = RegExp(r'\[[^\]]*\]');
String _titleKey(RawFeedItem item) => _titleKeys[item] ??= tagKey(item.title.replaceAll(_brackets, ' '));
String _makerKey(RawFeedItem item) => _makerKeys[item] ??= tagKey(item.developer);

const _label = r'\b(ch(?:ap(?:ter)?)?|ep(?:isode)?|part|pt|act|book|season)[\s._-]*';
final _labels = RegExp('$_label(?=\\d)', caseSensitive: false);
final _labelled = RegExp('$_label\\d+(?:[._-]\\d+)*', caseSensitive: false);

/// Words that make the same numbers a later build.
const _later = {'final', 'fix', 'fixed', 'hotfix', 'bugfix'};
const _earlier = {'alpha', 'beta', 'pre', 'prealpha', 'preview', 'rc', 'test', 'demo'};

List<int> _numbers(String v) {
  final all = [for (final m in RegExp(r'\d+').allMatches(v)) int.tryParse(m[0]!) ?? 0];
  while (all.length > 1 && all.last == 0) {
    all.removeLast();
  }
  return all;
}

int _byNumbers(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return a.length.compareTo(b.length);
}

/// Where a version with the same numbers as another stands: before the plain
/// release, at it, or after it, then its single letter ("1.8.3b").
(int, String) _stage(String v) {
  final words = {for (final m in RegExp('[a-z]+').allMatches(v)) m[0]!};
  final letter = RegExp(r'\d([a-z])(?![a-z\d])').allMatches(v).lastOrNull?[1] ?? '';
  final stage = words.any(_later.contains) ? 1 : (words.any(_earlier.contains) ? -1 : 0);
  return (stage, letter);
}

/// Whether the release a site calls [a] is newer (above 0) or older (below 0)
/// than the one another calls [b], or the same (0). Null when they can't be
/// compared, such as "Chapter 3" and "0.2".
///
/// Sites spell versions their own way, so only the numbers count, and the few
/// words that say a build is later or earlier: "Ch.2 v2.2" is "Chapter 2 -
/// 2.2", "9.0" is "9", and "0.7 Final" is newer than "0.7".
int? compareReleases(String a, String b) {
  a = a.trim().toLowerCase();
  b = b.trim().toLowerCase();
  if (a == b) return 0;
  if (a.isEmpty || b.isEmpty) return a.isEmpty ? -1 : 1;
  var na = _numbers(a), nb = _numbers(b);
  if (na.isEmpty || nb.isEmpty) {
    final fa = _stage(a).$1 == 1, fb = _stage(b).$1 == 1;
    return fa == fb ? null : (fa ? 1 : -1);
  }
  if (_byNumbers(na, nb) != 0) {
    Set<String> kinds(String v) => {
          for (final m in _labels.allMatches(v))
            m[1]!.startsWith('ch') ? 'chapter' : (m[1]!.startsWith('ep') ? 'episode' : (m[1] == 'pt' ? 'part' : m[1]!)),
        };
    final ka = kinds(a), kb = kinds(b);
    if (ka.length != kb.length || !ka.containsAll(kb)) {
      // One names its chapter and the other doesn't: the rest has to decide.
      if (ka.isNotEmpty && kb.isNotEmpty) return null;
      if (ka.isNotEmpty) na = _numbers(a.replaceAll(_labelled, ' '));
      if (kb.isNotEmpty) nb = _numbers(b.replaceAll(_labelled, ' '));
      if (na.isEmpty || nb.isEmpty) return null;
    }
    final by = _byNumbers(na, nb);
    if (by != 0) return by;
  }
  final sa = _stage(a), sb = _stage(b);
  return sa.$1 != sb.$1 ? sa.$1.compareTo(sb.$1) : sa.$2.compareTo(sb.$2);
}

/// [items] as cards, one per game (#89). The newest version gets the card. When
/// several sites have it, the first to post it does and the others are named
/// on it. When versions can't be compared, the later post counts as newer.
List<FeedCardItem> feedCards(List<RawFeedItem> items) {
  // A post that doesn't name its developer goes with the one its title has.
  final makers = <String, Set<String>>{};
  for (final i in items) {
    if (_makerKey(i).isNotEmpty) makers.putIfAbsent(_titleKey(i), () => {}).add(_makerKey(i));
  }
  final games = <String, List<RawFeedItem>>{};
  for (final (n, i) in items.indexed) {
    final known = _makerKey(i).isEmpty ? makers[_titleKey(i)] : null;
    final key = feedGameKey(i, developer: known?.length == 1 ? known!.first : null);
    games.putIfAbsent(key.isEmpty ? '#$n' : key, () => []).add(i);
  }
  final cards = <RawFeedItem, FeedCardItem>{};
  for (final posts in games.values) {
    final card = _card(posts);
    cards[card.item] = card;
  }
  return [for (final i in items) ?cards[i]];
}

/// Earliest first, those without a date last.
int _byDate(RawFeedItem a, RawFeedItem b) {
  final x = a.publishedAt, y = b.publishedAt;
  if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
  return x.compareTo(y);
}

FeedCardItem _card(List<RawFeedItem> posts) {
  if (posts.length == 1) return FeedCardItem(posts.single);
  String version(RawFeedItem i) => extractFeedVersion(i) ?? '';
  final ordered = [...posts]..sort(_byDate);
  var best = ordered.first;
  for (final i in ordered.skip(1)) {
    final by = compareReleases(version(i), version(best));
    if (by == null ? i.publishedAt != null : by > 0) best = i;
  }
  final same = [for (final i in ordered) if (compareReleases(version(i), version(best)) == 0) i];
  final sites = {same.first.source};
  return FeedCardItem(same.first, [for (final i in same.skip(1)) if (sites.add(i.source)) i]);
}
