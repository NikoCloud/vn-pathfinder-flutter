// #61: the Feed's tag filter lists every tag, merged by spelling, with
// counts, plus the tags you added.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/providers/feed_view_provider.dart';

RawFeedItem _item(String site, List<String> tags) => RawFeedItem(
      id: '$site::${tags.join()}',
      source: site,
      sourceLabel: site,
      title: 'Lantern Bay',
      rawBody: 'Version: 0.5\nTags: ${tags.join(', ')}',
      url: 'https://example.test/threads/x.1/',
    );

void main() {
  test('spellings from different sites are one tag, in the most common spelling, counted per release', () {
    final list = feedTagList([
      _item('f95zone', ['Big Ass', 'Romance']),
      _item('lewdcorner', ['big-ass', 'romance', 'big ass']),
      _item('azc', ['big ass']),
    ]);
    final bigass = list.firstWhere((t) => t.key == 'bigass');
    expect(bigass.label, 'big ass');
    expect(bigass.count, 3, reason: 'three releases, one listing it twice');
    expect(list.map((t) => t.label), ['big ass', 'romance'], reason: 'A to Z');
  });

  test('your added tags and picked tags stay listed at 0', () {
    final list = feedTagList([_item('f95zone', ['romance'])], added: ['Cross-dressing'], picked: {'netorare'});
    expect([for (final t in list) (t.label, t.count, t.added)],
        [('cross-dressing', 0, true), ('netorare', 0, false), ('romance', 1, false)]);
  });

  test('a picked tag matches every spelling', () {
    final rows = [
      FeedRow(item: _item('lewdcorner', ['big-ass']), version: '0.5'),
      FeedRow(item: _item('azc', ['Big Ass']), version: '0.5'),
      FeedRow(item: _item('f95zone', ['romance']), version: '0.5'),
    ];
    const filter = FeedFilter(wanted: {'bigass'});
    expect(rows.where((r) => matchesFeedFilter(r, filter)).length, 2);
  });
}
