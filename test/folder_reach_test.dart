// #62: folder checks that never block, and remember a drive or share that
// didn't answer.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/folder_reach.dart';

void main() {
  setUp(FolderReach.reset);

  test('the drive or share a path lives on', () {
    expect(FolderReach.rootOf(r'\\cachyos\vault\RenPy\Game-1.0'), r'\\cachyos\vault');
    expect(FolderReach.rootOf(r'\\CachyOS\Vault'), r'\\cachyos\vault');
    expect(FolderReach.rootOf(r's:\RenPy\Game'), r'S:\');
  });

  test('an existing folder is found, a missing one in a reachable place is not, and both mark the drive reachable', () async {
    final tmp = Directory.systemTemp.createTempSync('vnpf_reach_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(await FolderReach.exists(tmp.path), isTrue);
    expect(await FolderReach.exists(p.join(tmp.path, 'nope')), isFalse);
    expect(FolderReach.known(tmp.path), isTrue);
  });

  test('background work returns its result, and its own errors reach the caller', () async {
    final tmp = Directory.systemTemp.createTempSync('vnpf_reach_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    File(p.join(tmp.path, 'a.txt')).writeAsStringSync('hello');
    final path = p.join(tmp.path, 'a.txt');
    expect(await FolderReach.run(tmp.path, () => File(path).readAsStringSync()), 'hello');
    await expectLater(FolderReach.run(tmp.path, () => File('$path.missing').readAsStringSync()), throwsA(isA<FileSystemException>()));
    expect(FolderReach.known(tmp.path), isTrue, reason: 'a missing file is not an offline drive');
  });

  test('work that runs past its limit counts as unreachable, and the drive is then known offline', () async {
    final tmp = Directory.systemTemp.createTempSync('vnpf_reach_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await expectLater(
      FolderReach.run(tmp.path, () => sleep(const Duration(seconds: 2)), limit: const Duration(milliseconds: 200)),
      throwsA(isA<FolderUnreachable>()),
    );
    expect(FolderReach.known(tmp.path), isFalse);
    // Asked again, it answers at once without trying.
    expect(await FolderReach.exists(tmp.path), isFalse);
  });
}
