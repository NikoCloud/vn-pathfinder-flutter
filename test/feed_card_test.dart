import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_card.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';

RawFeedItem post(String source, String version, int hour, {String title = 'Some Game', String dev = 'Dev One'}) => RawFeedItem(
      id: '$source::$title::$version',
      source: source,
      sourceLabel: source,
      title: title,
      rawBody: 'Version: $version',
      url: 'https://example.test/$source/$title',
      publishedAt: DateTime.utc(2026, 12, 20, hour),
      author: dev,
    );

List<String> cards(List<RawFeedItem> items) =>
    [for (final c in feedCards(items)) '${c.item.title} ${extractFeedVersion(c.item)} ${[c.item, ...c.also].map((i) => i.source).join('+')}'];

void main() {
  test('the same version: the first site to post it, with the others added', () {
    expect(cards([post('azc', '2.2', 9), post('lewdcorner', 'Chapter 2   2.2', 6), post('f95zone', 'Ch.2 v2.2', 4)]),
        ['Some Game Ch.2 v2.2 f95zone+lewdcorner+azc']);
  });

  test('a newer version replaces the older one, whoever has it', () {
    expect(cards([post('lewdcorner', '1.1', 8), post('f95zone', '1.0', 4)]), ['Some Game 1.1 lewdcorner']);
  });

  test('an old version posted late does not take the card back', () {
    expect(cards([post('lewdcorner', '0.1.9', 9), post('f95zone', '0.1.9.2', 4)]), ['Some Game 0.1.9.2 f95zone']);
  });

  test('final is newer than the plain version, and never a second card', () {
    expect(cards([post('f95zone', '0.7', 9), post('azc', '0.7 Final', 4)]), ['Some Game 0.7 Final azc']);
  });

  test('versions that cannot be compared go by the later post', () {
    expect(cards([post('lewdcorner', 'Chapter 3', 9), post('f95zone', '0.2', 4)]), ['Some Game Chapter 3 lewdcorner']);
  });

  test('a sequel and another developer keep their own cards', () {
    expect(cards([post('f95zone', '0.1', 9, title: 'Some Game 2'), post('f95zone', '1.0', 4)]), hasLength(2));
    expect(cards([post('f95zone', '1.0', 9, dev: 'Dev Two'), post('lewdcorner', '1.0', 4)]), hasLength(2));
  });

  test('a post without a developer joins the only one its title has', () {
    expect(cards([post('f95zone', '1.0', 9, dev: ''), post('lewdcorner', '1.0', 4)]), ['Some Game 1.0 lewdcorner+f95zone']);
  });

  test('titles in other scripts are compared too', () {
    expect(cards([post('f95zone', '1.0', 9, title: '夏の村'), post('azc', '1.0', 4, title: '夏の村'), post('azc', '1.0', 5, title: '冬の村')]), hasLength(2));
  });

  test('hiding the first site moves the card to the next', () {
    final rows = buildFeedRows(
      items: [post('lewdcorner', '1.0', 9), post('f95zone', '1.0', 4)],
      matcher: FeedMatcher(const [], const {}),
      hiddenSites: {'f95zone'},
      watching: const {},
      muted: const {},
      seenAt: null,
    );
    expect(rows.single.sites, ['lewdcorner']);
  });

  test('how releases compare', () {
    const same = [
      ('Ep.3', 'Episode 3'), ('0.6.1 beta', '0.6.1 - beta'), ('9.0', 'Chapter 9'), ('0.24', 'v0.24.0'), ('Ch.3 v0.12', '0.12'),
      ('1.12.1 - 2', '1.12.1-2'), ('0.5 Public', '0.5'),
    ];
    for (final (a, b) in same) {
      expect(compareReleases(a, b), 0, reason: '$a = $b');
      expect(compareReleases(b, a), 0, reason: '$b = $a');
    }
    const newer = [
      ('1.1', '1.0'), ('0.10', '0.9'), ('1.8.3b', '1.8.3'), ('0.4.10', '0.4.10 demo'), ('Final', '0.9'), ('0.13', 'Ch.3 v0.12'),
      ('Ch.2 v0.3', 'Ch.1 v0.9'), ('0.7 Final', '0.7'), ('1.0', ''),
    ];
    for (final (a, b) in newer) {
      expect(compareReleases(a, b), greaterThan(0), reason: '$a > $b');
      expect(compareReleases(b, a), lessThan(0), reason: '$b < $a');
    }
    expect(compareReleases('Chapter 3', '0.2'), isNull);
    expect(compareReleases('Episode 3', 'Chapter 4'), isNull);
  });
}
