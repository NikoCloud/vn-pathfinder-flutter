// #66: a forum's public feed leaves the banner out, so the Feed takes it from
// the thread and keeps it for the thread's next rows.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/services/feed_service.dart';

void main() {
  test('a thread read gives its banner, full size', () {
    final t = FeedService.parseThreadDates(
        '{"posted":"2026-12-01T10:00:00+0000","edited":null,"banner":"https://lewdcorner.com/attachments/banner-png.902094/"}');
    expect(t?.banner, 'https://lewdcorner.com/attachments/banner-png.902094/');
    expect(FeedService.parseThreadDates('{"posted":"2026-12-01T10:00:00+0000","banner":""}')?.banner, '');
    expect(FeedService.parseThreadDates('{"posted":"2026-12-01T10:00:00+0000"}')?.banner, '');
  });

  test('a row takes the banner in place of the screenshot it had', () {
    final row = RawFeedItem(
      id: 'azc::1',
      source: 'azc',
      sourceLabel: 'AzC',
      title: 'Some Game',
      rawBody: '<p>Version 0.2</p><img src="https://azkoselscorner.com/data/attachments/1/111-thumb.jpg">',
      url: 'https://azkoselscorner.com/index.php?threads/some-game.1/',
      author: 'Dev',
      channelName: 'AzC Games',
    );
    expect(row.coverUrl, contains('111-thumb'));
    final banner = row.withCover('https://azkoselscorner.com/attachments/banner.5/');
    expect(banner.coverUrl, 'https://azkoselscorner.com/attachments/banner.5/');
    expect(banner.overview, isNot(contains('[cover]')));
    // A second banner replaces the first, never piles up.
    final again = banner.withCover('https://azkoselscorner.com/attachments/banner.6/');
    expect(RegExp(r'\[cover\]').allMatches(again.rawBody).length, 1);
    expect(again.coverUrl, endsWith('banner.6/'));
  });
}
