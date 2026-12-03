// #54: finding screenshots, and keeping them when a version is removed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/services/screenshots.dart';
import 'package:vn_pathfinder/utils/app_paths.dart';

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('vnp_shots'));
  tearDown(() => temp.deleteSync(recursive: true));

  File shot(String folder, String name, DateTime at) => File(p.join(folder, name))
    ..createSync(recursive: true)
    ..writeAsBytesSync([1, 2, 3])
    ..setLastModifiedSync(at);

  GameGroup game(String key, Map<String, String> versions) => GameGroup(
        baseKey: key,
        displayName: key,
        versions: [
          for (final e in versions.entries)
            GameVersion(
              folderName: p.basename(e.value),
              folderPath: Directory(e.value),
              baseKey: key,
              versionStr: e.key,
              displayName: key,
              localSaveDir: Directory('saves'),
            ),
        ],
      );

  test("Ren'Py's names only", () {
    expect(isGameScreenshot('screenshot0001.png'), isTrue);
    expect(isGameScreenshot('Screenshot12.JPG'), isTrue);
    expect(isGameScreenshot('screenshot_1.png'), isFalse, reason: "the app's own gallery names");
    expect(isGameScreenshot('cover.png'), isFalse);
  });

  test('found in each version and its game folder, newest first', () {
    final v1 = p.join(temp.path, 'Game-0.1'), v2 = p.join(temp.path, 'Game-0.2');
    shot(v1, 'screenshot0001.png', DateTime(2026, 1, 1));
    shot(p.join(v2, 'game'), 'screenshot0001.png', DateTime(2026, 3, 1));
    shot(v2, 'screenshot0002.png', DateTime(2026, 2, 1));
    shot(v2, 'notes.png', DateTime(2026, 4, 1));
    final shots = shotsFor(game('game', {'0.1': v1, '0.2': v2}));
    expect(shots.map((s) => s.taken.month), [3, 2, 1]);
    expect(shots.map((s) => s.version), ['0.2', '0.2', '0.1']);
  });

  test('a removed version\'s screenshots are kept in the app\'s data, with their version and time', () {
    final v1 = p.join(temp.path, 'Game-0.1');
    final at = DateTime(2026, 5, 6, 7, 8);
    shot(v1, 'screenshot0001.png', at);
    shot(p.join(v1, 'game'), 'screenshot0001.png', at);
    expect(keepScreenshots(v1, baseKey: 'game', version: '0.1'), 2);
    expect(screenshotsIn(v1), isEmpty);
    final kept = keptFolder('game').listSync().whereType<File>().map((f) => p.basename(f.path)).toList()..sort();
    expect(kept, ['0.1 screenshot0001 (2).png', '0.1 screenshot0001.png']);
    expect(p.isWithin(appDataPath(), keptFolder('game').path), isTrue, reason: 'tests use a temp app data folder');

    final shots = shotsFor(game('game', {}));
    expect(shots.length, 2);
    expect(shots.every((s) => s.kept && s.version == '0.1' && s.taken == at), isTrue);
    keptFolder('game').deleteSync(recursive: true);
  });

  test('export never overwrites', () {
    final a = shot(p.join(temp.path, 'a'), 'screenshot0001.png', DateTime(2026));
    final b = shot(p.join(temp.path, 'b'), 'screenshot0001.png', DateTime(2026));
    final out = p.join(temp.path, 'out');
    expect(exportShots([a, b], out), 2);
    expect(Directory(out).listSync().map((e) => p.basename(e.path)).toSet(), {'screenshot0001.png', 'screenshot0001 (2).png'});
  });
}
