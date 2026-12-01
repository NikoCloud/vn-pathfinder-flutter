// #58: the Feed's search asks the ticked sites, keeping versions and
// developers, and dropping threads that aren't game listings. Canned pages,
// invented games.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/feed_item.dart';
import 'package:vn_pathfinder/services/feed_service.dart';
import 'package:vn_pathfinder/services/scraping_service.dart';

/// Serves a canned forum search page, and canned F95Zone list data.
class _Fake extends ScrapingService {
  final asked = <String>[];
  @override
  Future<String> getString(String url) async {
    asked.add(url);
    return '''
<html data-logged-in="true"><body><ol>
<li class="block-row"><h3 class="contentRow-title"><a href="/threads/lantern-bay.7/">Lantern Bay [v0.6] [Quillfen]</a></h3></li>
<li class="block-row"><h3 class="contentRow-title"><a href="/threads/chat.8/">Lantern Bay discussion</a></h3></li>
<li class="block-row"><h3 class="contentRow-title"><a href="/threads/lantern-bay-2.9/">Lantern Bay 2 [Ch.3 v1.1] [Quillfen]</a></h3></li>
</ol></body></html>''';
  }

  @override
  Future<dynamic> evalOnPage(String url, String script) async {
    asked.add(url);
    return '{"status":"ok","msg":{"data":[{"thread_id":111,"title":"Lantern Bay","creator":"Quillfen","version":"v0.6",'
        '"date":"2 days","ts":1795000000,"tags":[],"prefixes":[]}]}}';
  }
}

void main() {
  test('forum results become Feed rows with version and developer; non-game threads are left out', () async {
    final fake = _Fake();
    final r = await FeedService.searchSites(fake, 'lantern bay', {'azc'});
    expect(r.failed, isEmpty);
    expect([for (final i in r.items) (i.title, extractFeedVersion(i), i.developer)], [
      ('Lantern Bay', 'v0.6', 'Quillfen'),
      ('Lantern Bay 2', 'Ch.3 v1.1', 'Quillfen'),
    ]);
    expect(r.items.first.url, 'https://azkoselscorner.com/threads/lantern-bay.7/');
    expect(r.items.first.publishedAt, isNull, reason: 'dated later by reading the thread');
  });

  test('only the sites asked for are searched, F95Zone through its list data', () async {
    final fake = _Fake();
    final r = await FeedService.searchSites(fake, 'lantern bay', {'f95zone'});
    expect(fake.asked.single, contains('latest_data.php'));
    expect(fake.asked.single, contains('search=lantern+bay'));
    expect(r.items.single.source, 'f95zone');
  });

  test('an empty search asks nothing', () async {
    final fake = _Fake();
    final r = await FeedService.searchSites(fake, '  ', {'f95zone', 'azc'});
    expect(r.items, isEmpty);
    expect(fake.asked, isEmpty);
  });
}
