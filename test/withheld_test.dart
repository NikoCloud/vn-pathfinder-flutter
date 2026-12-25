// Games tagged as sexualizing minors stay out of the Feed on every site.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';
import 'package:vn_pathfinder/services/withheld.dart';

RawFeedItem _row(String source, String title, List<String> tags, {String dev = 'Studio'}) => RawFeedItem(
      id: '$source::$title',
      source: source,
      sourceLabel: source,
      title: title,
      rawBody: 'Version: v1\nDeveloper: $dev',
      url: 'https://$source.example/threads/x.${title.hashCode.abs()}/',
      publishedAt: DateTime.utc(2026, 12),
    ).withTags(tags);

Set<String> _shown(List<RawFeedItem> items, {Set<String> hidden = const {}}) => {
      for (final r in buildFeedRows(
          items: items, matcher: FeedMatcher(const [], const {}), hiddenSites: hidden, watching: const {}, muted: const {}, seenAt: null))
        r.item.title,
    };

void main() {
  test('every spelling counts, and similar words do not', () {
    for (final t in ['loli', 'Loli', 'lolicon', 'loli-con', 'Shota', 'shotacon']) {
      expect(isWithheld(['romance', t]), isTrue, reason: t);
    }
    expect(isWithheld(['romance', 'lollipop', 'gothic lolita fashion', 'short hair']), isFalse);
    expect(isWithheld(const []), isFalse);
  });

  test('left out on every site', () {
    expect(_shown([
      for (final s in ['f95zone', 'lewdcorner', 'azc']) ...[
        _row(s, 'Kept $s', ['romance']),
        _row(s, 'Left out $s', ['romance', 'loli']),
      ],
    ]), {'Kept f95zone', 'Kept lewdcorner', 'Kept azc'});
  });

  test("a site without the tag, or a site you've hidden, doesn't let the game through", () {
    final items = [_row('f95zone', 'Some Game', ['romance']), _row('lewdcorner', 'Some Game', ['shota'])];
    expect(_shown(items), isEmpty);
    expect(_shown(items, hidden: {'lewdcorner'}), isEmpty);
    expect(_shown([items.first, _row('lewdcorner', 'Some Game', ['shota'], dev: 'Another')]), isEmpty,
        reason: 'the same title and version');
  });

  test("Azkosel's Corner's games wait until their tags are known", () {
    expect(_shown([_row('azc', 'Unread', const [])]), isEmpty);
    expect(_shown([_row('f95zone', 'Unread', const [])]), {'Unread'});
  });
}
