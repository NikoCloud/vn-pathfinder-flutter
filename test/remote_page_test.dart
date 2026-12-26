import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/providers/game_details_provider.dart';
import 'package:vn_pathfinder/providers/thread_provider.dart';
import 'package:vn_pathfinder/services/metadata_service.dart';
import 'package:vn_pathfinder/services/remote_page.dart';
import 'package:vn_pathfinder/services/thread_parser.dart';

/// The game page a phone gets (#82).
void main() {
  RawFeedItem item() => RawFeedItem(
        id: 'f95zone::https://f95zone.to/threads/1/',
        source: 'f95zone',
        sourceLabel: 'F95Zone',
        title: 'Lantern Bay',
        rawBody: 'Version: 0.5\nDeveloper: Studio\nTags: romance',
        url: 'https://f95zone.to/threads/1/',
      );

  Map<String, dynamic> section(Map<String, dynamic> page, String title) =>
      (page['sections'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['title'] == title, orElse: () => const {});

  test('before its thread is read, the page has what the Feed knows', () {
    final d = gameDetails(item: item());
    expect(d.latest, '0.5');
    expect(d.developer, 'Studio');
    final page = remotePage('feed:1', d, loading: true);
    expect(page['loading'], isTrue);
    expect(section(page, 'Tags')['tags'], ['romance']);
    expect(section(page, 'Screenshots'), isEmpty);
  });

  test("the thread adds the synopsis, pictures and the latest version's notes", () {
    const thread = ThreadInfo(
      MetadataResult(
        provider: 'f95zone',
        id: '1',
        developer: '',
        sourceUrl: '',
        title: 'Lantern Bay',
        synopsis: 'A quiet harbour town.',
        tags: ['Romance', 'mystery'],
        screenshotUrls: ['https://example.com/a.png', 'https://example.com/b.png'],
      ),
      ThreadDownloads(changes: [
        ThreadChange('v0.5', ['A new chapter']),
        ThreadChange('0.4', ['Old news']),
      ]),
    );
    final d = gameDetails(item: item(), thread: thread);
    final page = remotePage('feed:1', d, siteLinks: [(label: 'Open on F95Zone', url: 'https://f95zone.to/threads/1/')]);
    expect(section(page, 'About this game')['text'], 'A quiet harbour town.');
    expect(section(page, 'Tags')['tags'], hasLength(2), reason: 'one tag per spelling');
    final news = (page['sections'] as List).firstWhere((s) => s['type'] == 'list') as Map;
    expect(news['items'], ['A new chapter']);
    final shots = section(page, 'Screenshots')['shots'] as List;
    expect(shots, hasLength(2));
    expect(shotKeyOf('${shots.first}'), remoteShotKey('https://example.com/a.png'));
    expect(shotKeyOf('full:${shotKeyOf('${shots.first}')}'), remoteShotKey('https://example.com/a.png'));
    expect(jsonEncode(page), isNot(contains('example.com')), reason: 'pictures are ids, not addresses');
  });

  test("your screenshots go without the PC's paths", () {
    final page = remotePage('lantern', gameDetails(item: item()), yourShots: [r'C:\Games\Lantern\shot1.png']);
    expect(section(page, 'Your screenshots')['shots'], hasLength(1));
    expect(jsonEncode(page), isNot(contains('Games')));
    expect(shotKeyOf('feed:123'), isNull);
    expect(shotKeyOf('lantern'), isNull);
  });
}
