// Outside links open only as web pages; thread links only on the forums.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/redirect_guard.dart';
import 'package:vn_pathfinder/utils/web_link.dart';

void main() {
  test('only http and https addresses with a host are opened', () {
    expect(webUri('https://filebarn.example/a'), isNotNull);
    expect(webUri(' http://filebarn.example '), isNotNull);
    for (final bad in ['file:///C:/Windows/notepad.exe', r'\server\share\x.exe', 'ms-settings:', 'javascript:alert(1)', 'https://', '']) {
      expect(webUri(bad), isNull, reason: bad);
    }
  });

  test('thread links must be https on a forum', () {
    expect(isForumUrl('https://f95zone.to/threads/game.1/'), isTrue);
    expect(isForumUrl('http://f95zone.to/threads/game.1/'), isFalse);
    expect(isForumUrl('https://f95zone.to.filebarn.example/threads/1'), isFalse);
    expect(isForumUrl('file:///f95zone.to'), isFalse);
  });
}
