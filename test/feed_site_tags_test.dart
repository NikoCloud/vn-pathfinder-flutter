// The Feed's tags: F95Zone's numbers named from its own list, tags read from
// a thread when a site's feed has none, and every site's tags on one row.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/providers/feed_provider.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';
import 'package:vn_pathfinder/services/feed_service.dart';

RawFeedItem _row(String source, {String title = 'Some Game', String dev = 'Studio', String version = 'v0.2', List<String> tags = const [], int hour = 1}) =>
    RawFeedItem(
      id: '$source::$title',
      source: source,
      sourceLabel: source,
      title: title,
      rawBody: 'Version: $version\nDeveloper: $dev',
      url: 'https://$source.example/threads/x.${title.hashCode.abs()}/',
      publishedAt: DateTime.utc(2026, 12, 1, hour),
      author: dev,
    ).withTags(tags);

void main() {
  test("F95Zone's numbered tags take the site's own names, and unknown ones aren't guessed", () {
    final names = FeedService.parseF95TagNames('{"1507":"2dcg","107":"3dcg","x":"no","5":7}');
    expect(names, {1507: '2dcg', 107: '3dcg'});
    final row = FeedService.parseF95List(
            '{"status":"ok","msg":{"data":[{"thread_id":1,"title":"Some Game","creator":"Studio","version":"v1","ts":1761900000,"tags":[107,999999]}]}}')
        .single;
    expect(row.tagIds, [107, 999999]);
    expect(row.namedTags(names).tags, ['3dcg']);
    expect(row.namedTags({...names, 999999: 'later'}).tags, ['3dcg', 'later'], reason: 'the numbers are kept');
    expect(row.plainBody, isNot(contains('999999')), reason: 'never shown');
    expect(FeedService.parseF95TagNames('<pre>Sorry, you have to be logged in</pre>'), isEmpty);
  });

  test("a thread's tags are read with its dates, without engine and status tags", () {
    final t = FeedService.parseThreadDates(
        '{"posted":"2026-12-01T10:00:00+0000","tags":["romance","Romance","ren\'py","completed",""," big city "]}');
    expect(t?.tags, ['romance', 'big city']);
    expect(FeedService.parseThreadDates('{"posted":"2026-12-01T10:00:00+0000"}')?.tags, isEmpty);
  });

  test("Azkosel's Corner's feed links are https from the start", () {
    final row = FeedService.parseRss(
      '<rss><channel><title>Games</title><item><title>Some Game [v0.2] [Studio]</title>'
      '<link>http://azkoselscorner.com/index.php?threads/some-game.12/</link></item></channel></rss>',
      source: 'azc', label: 'AzC', feedUrl: '',
    ).single;
    expect(row.url, 'https://azkoselscorner.com/index.php?threads/some-game.12/');
    expect(row.withTags(['a', 'b']).withTags(['c']).tags, ['c']);
  });

  test("one row carries every site's tags for the same game, its own first", () {
    final rows = [
      _row('f95zone', tags: ['romance', 'big city']),
      _row('lewdcorner', tags: ['Romance', 'mystery'], hour: 2),
      _row('azc', tags: ['drama'], version: 'v0.1', hour: 3), // behind, but the same developer
      _row('lewdcorner', title: 'Other Game', tags: ['space'], hour: 4),
    ];
    final feed = buildFeedRows(
      items: rows, matcher: FeedMatcher(const [], const {}), hiddenSites: const {}, watching: const {}, muted: const {}, seenAt: null);
    expect(feed.first.item.source, 'f95zone');
    expect(feed.first.item.tags, ['romance', 'big city', 'mystery', 'drama']);
    expect(feed.last.item.tags, ['space']);
  });

  test('a different game with the same title keeps its own tags', () {
    final a = _row('f95zone', tags: ['romance']);
    final b = _row('lewdcorner', dev: 'Another', version: 'v9', tags: ['horror']);
    expect(withSharedTags([a, b], [a, b]).map((r) => r.tags), [['romance'], ['horror']]);
  });

  test("a feed saved by an older version drops F95Zone's wrong tags and reads its list again", () {
    final old = {
      'format': 3,
      'last_refreshed': '2026-12-01T00:00:00.000',
      'items': [
        for (final s in ['f95zone', 'lewdcorner']) _row(s, tags: ['stealth']).toJson()..['channel_name'] = 'Latest Updates',
      ],
      'sites': {for (final s in ['f95zone', 'lewdcorner']) s: {'caught_up_to': '2026-12-01T00:00:00.000'}},
    };
    final saved = SavedFeed.read(old);
    expect(saved.outdated, isTrue);
    expect({for (final i in saved.items) i.source: i.tags}, {'f95zone': <String>[], 'lewdcorner': ['stealth']});
    expect(saved.sites.keys, ['lewdcorner']);
    expect(SavedFeed.read({...old, 'format': 4}).sites.keys, ['f95zone', 'lewdcorner']);
  });
}
