// LewdCorner turns away plain requests (Cloudflare), so the logged-out copy
// of a thread, which links thumbnails for images the logged-in page embeds at
// full size, is read by the app's browser with no cookies sent.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/metadata_service.dart';
import 'package:vn_pathfinder/services/scraping_service.dart';

class _Browser extends ScrapingService {
  final String answer;
  final scripts = <String>[];
  final origins = <String>[];
  _Browser(this.answer);

  @override
  bool get isInitialized => true;

  @override
  Future<T> holdOnOrigin<T>(String url, Future<T> Function(Future<dynamic> Function(String js) run) job) {
    origins.add(url);
    return job((js) async {
      scripts.add(js);
      return js.contains('fetch(') ? 'started' : answer;
    });
  }
}

void main() {
  const thread = 'https://lewdcorner.com/threads/some-game.123/';

  test('the page is read on its own site without the sign-in cookies', () async {
    final browser = _Browser('OK:<html>signed out</html>');
    expect(await MetadataService.readSignedOut(thread, browser), '<html>signed out</html>');
    expect(browser.origins.single, 'https://lewdcorner.com/');
    expect(browser.scripts.first, contains("credentials: 'omit'"));
  });

  test('a refused page is nothing, and other sites are never read', () async {
    expect(await MetadataService.readSignedOut(thread, _Browser('ERR:403')), isNull);
    final browser = _Browser('OK:x');
    expect(await MetadataService.readSignedOut('https://example.com/page', browser), isNull);
    expect(browser.origins, isEmpty);
  });
}
