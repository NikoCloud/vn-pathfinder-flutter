// Finding a game's F95Zone thread by title, for update alerts. F95Zone
// refuses this search to plain requests since late November 2026, so it goes
// through the app's browser, like the Feed.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/scraping_service.dart';
import 'package:vn_pathfinder/services/update_check_service.dart';

class _Browser extends ScrapingService {
  final String body;
  final asked = <String>[];
  _Browser(this.body);
  @override
  Future<dynamic> evalOnPage(String url, String script) async {
    asked.add(url);
    return body;
  }
}

const _answer = '{"status":"ok","msg":{"data":['
    '{"thread_id":101,"title":"Agent17","version":"0.25.9","rating":4.6,"creator":"Dark Silver"},'
    '{"thread_id":102,"title":"Agent17 Remake","version":"0.1","rating":0,"creator":"Someone"}]}}';

void main() {
  test('the search goes through the browser and finds the one exact title', () async {
    final browser = _Browser(_answer);
    final row = await UpdateCheckService.findF95Thread('Agent17', browser);
    expect(row?.id, 101);
    expect(row?.creator, 'Dark Silver');
    expect(browser.asked.single, contains('latest_data.php'));
    expect(browser.asked.single, contains('search=agent17'));
  });

  test("a page that isn't the data is an error, not \"no game\"", () async {
    await expectLater(UpdateCheckService.searchF95('Agent17', _Browser('Access denied')), throwsException);
    expect(UpdateCheckService.parseF95Rows('{"status":"ok","msg":{"data":[]}}'), isEmpty);
  });
}
