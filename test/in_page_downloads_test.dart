import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/browser/app_browser.dart';
import 'package:vn_pathfinder/services/in_page_downloads.dart';

/// Mega's way of saving (#47): a companion file while it writes, and what it
/// has so far put into the real one every quarter.
void main() {
  late Directory dir;
  late List<BrowserDownload> events;
  late InPageDownloads watch;
  var now = DateTime(2026);

  String at(String name) => p.join(dir.path, name);
  void write(String name, int size, {bool whole = false}) {
    final b = Uint8List(size)..setAll(0, [0x50, 0x4b, 3, 4]);
    if (whole) b.setAll(size - 22, [0x50, 0x4b, 5, 6]);
    File(at(name)).writeAsBytesSync(b);
  }

  void pass(int checks) {
    for (var i = 0; i < checks; i++) {
      now = now.add(const Duration(seconds: 2));
      watch.check(now);
    }
  }

  List<String> states() => [for (final e in events) if (e.state != BrowserDownloadState.progress) e.state.name];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vnp_inpage_');
    events = [];
    write('Old.zip', 500, whole: true);
    write('Stale.zip.crswap', 500);
    var id = -1;
    watch = InPageDownloads(dir.path, report: events.add, nextId: () => id--, reported: {});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a file that sits unchanged a quarter of the way in is not finished', () {
    write('Game.zip', 0 + 4);
    write('Game.zip.crswap', 1000);
    pass(1);
    expect(states(), ['started']);
    write('Game.zip', 1000);
    pass(200);
    expect(states(), ['started']);
    expect(watch.active, isTrue);
    write('Game.zip.crswap', 4000);
    pass(1);
    expect(events.last.received, 4000);
    File(at('Game.zip.crswap')).deleteSync();
    write('Game.zip', 4000, whole: true);
    pass(2);
    expect(states(), ['started', 'completed']);
    expect(events.last.path, at('Game.zip'));
    expect({for (final e in events) e.id}, {-1});
    pass(5);
    expect(states(), hasLength(2));
  });

  test('one its page left unfinished is reported as stopped, not as a game', () {
    write('Game.zip', 1000);
    write('Game.zip.crswap', 1000);
    pass(1);
    File(at('Game.zip.crswap')).deleteSync();
    pass(10);
    expect(states(), ['started']);
    pass(25);
    expect(states(), ['started', 'interrupted']);
    expect(events.last.reason, 17);
    expect(File(at('Game.zip')).existsSync(), isTrue);
  });

  test('cancelling on the page ends it', () {
    write('Game.zip.crswap', 1000);
    pass(1);
    File(at('Game.zip.crswap')).deleteSync();
    pass(2);
    expect(events.last.reason, 26);
    expect(watch.active, isFalse);
  });

  test('a whole archive that turns up is taken, a partial one is not', () {
    write('Part.zip', 800);
    write('Moved.zip', 800, whole: true);
    pass(5);
    expect([for (final e in events) '${p.basename(e.path)} ${e.state.name}'], ['Moved.zip started', 'Moved.zip completed']);
  });

  test('files from before are left alone', () {
    pass(40);
    expect(events, isEmpty);
  });
}
