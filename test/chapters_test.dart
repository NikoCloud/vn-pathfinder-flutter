// #28: games that ship each chapter as its own game.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/models/archive_item.dart';
import 'package:vn_pathfinder/services/chapters.dart';
import 'package:vn_pathfinder/services/scanner_service.dart';

GameVersion version(String folder) {
  final (key, v, name) = parseFolderName(folder);
  return GameVersion(
    folderName: folder,
    folderPath: Directory(folder),
    baseKey: key,
    versionStr: v,
    displayName: name,
    localSaveDir: Directory('$folder/game/saves'),
  );
}

void main() {
  test('chapter numbers in versions and folder names', () {
    expect(chapterOf('Chapter2_Version_0.1'), (2, '0.1'));
    expect(chapterOf('Chapter1'), (1, ''));
    expect(chapterOf('Episode_4'), (4, ''));
    expect(chapterOf('Ep3-v0.2'), (3, 'v0.2'));
    expect(chapterOf('0.4.5'), isNull);
    expect(chapterOf('V0.16'), isNull);
    expect(chapterOf('Peach'), isNull, reason: 'no number');
    expect(chapterOf('Epic 2'), isNull, reason: 'a word that starts like one');
  });

  test("Little Green Hill's chapters land in one game, and the page notices", () {
    final v1 = version('Littlegreenhill-Chapter1-pc'), v2 = version('Littlegreenhill-Chapter2_Version_0.1-pc');
    expect(v1.baseKey, v2.baseKey, reason: 'the scanner groups them, which is the risk');
    final g = GameGroup(baseKey: v1.baseKey, displayName: 'Littlegreenhill', versions: [v1, v2]);
    expect(looksEpisodic(g), isTrue);
    expect(chaptersIn(g), [1, 2]);
    final plain = GameGroup(baseKey: 'x', displayName: 'X', versions: [version('X-0.1-pc'), version('X-0.2-pc')]);
    expect(looksEpisodic(plain), isFalse);
  });

  test('splitting gives one game per chapter, only when asked', () {
    final v1 = version('Littlegreenhill-Chapter1-pc'), v2 = version('Littlegreenhill-Chapter2_Version_0.1-pc');
    final v2b = version('Littlegreenhill-Chapter2_Version_0.2-pc');
    final archive = ArchiveItem(archivePath: File('Littlegreenhill-Chapter2_Version_0.3-pc.zip'), baseKey: v1.baseKey, versionStr: 'Chapter2_Version_0.3');
    final g = GameGroup(baseKey: v1.baseKey, displayName: 'Littlegreenhill', versions: [v1, v2b, v2], archives: [archive]);
    expect(splitChapters([g], const {}), [g]);
    final split = splitChapters([g], {v1.baseKey});
    expect([for (final s in split) s.baseKey], ['littlegreenhill#ch1', 'littlegreenhill#ch2']);
    expect(split[1].chapter, 2);
    expect([for (final v in split[1].versions) v.versionStr], ['0.1', '0.2'], reason: 'the chapter is out of the version');
    expect(split[1].archives, [archive]);
    expect(split[0].archives, isEmpty);
    expect(split[1].effectiveTitle, 'Littlegreenhill: Chapter 2');
    expect(splitFrom(split[1].baseKey), v1.baseKey);
    expect(seriesGames(v1.baseKey, split, const {}).map((s) => s.chapter), [1, 2]);
  });

  test('games linked by hand form a series in chapter order', () {
    final a = GameGroup(baseKey: 'mollyslife2', displayName: 'Mollys Life2', versions: [version('MollysLife2-0.3-pc')]);
    final b = GameGroup(baseKey: 'mollyslife1', displayName: 'Mollys Life1', versions: [version('MollysLife1-1.0-pc')]);
    final links = {'mollyslife1': 'mollyslife1', 'mollyslife2': 'mollyslife1'};
    expect(seriesOf(a, links), 'mollyslife1');
    expect(seriesOf(a, const {}), isNull);
    expect(seriesGames('mollyslife1', [a, b], links).map((g) => g.baseKey), ['mollyslife1', 'mollyslife2']);
  });
}
