// #67: an encrypted archive used to wait forever at 0%, because 7-Zip asked
// for the password on its input. It must fail at once and say a password is
// needed, and open with the right one. Uses the installed 7-Zip on archives
// made in a temp folder; skipped where 7-Zip isn't installed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/extraction_service.dart';

const _sevenZip = r'C:\Program Files\7-Zip\7z.exe';

void main() {
  final skip = File(_sevenZip).existsSync() ? false : '7-Zip is not installed';
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('vnpf_pw_'));
  tearDown(() => root.deleteSync(recursive: true));

  /// An archive of one file, protected by "secret"; [lockNames] hides the
  /// file list too, like a RAR made with "encrypt file names".
  String locked({required bool lockNames}) {
    final src = Directory(p.join(root.path, 'src'))..createSync();
    File(p.join(src.path, 'game.txt')).writeAsStringSync('hello');
    final archive = p.join(root.path, lockNames ? 'names.7z' : 'data.7z');
    final r = Process.runSync(_sevenZip, ['a', archive, p.join(src.path, 'game.txt'), '-psecret', if (lockNames) '-mhe=on']);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    return archive;
  }

  for (final lockNames in [true, false]) {
    test('no password: fails at once and asks for one (file names ${lockNames ? 'locked' : 'open'})', () async {
      final archive = locked(lockNames: lockNames);
      final out = Directory(p.join(root.path, 'out'))..createSync();
      await expectLater(
        ExtractionJob().extractWith7Zip(_sevenZip, archive, out.path, (_) {}).timeout(const Duration(seconds: 20)),
        throwsA(isA<ExtractionNeedsPassword>().having((e) => e.wrong, 'wrong', isFalse)),
      );
    }, skip: skip);
  }

  test('a wrong password says so; the right one extracts', () async {
    final archive = locked(lockNames: true);
    final out = Directory(p.join(root.path, 'out'))..createSync();
    await expectLater(
      ExtractionJob().extractWith7Zip(_sevenZip, archive, out.path, (_) {}, password: 'nope').timeout(const Duration(seconds: 20)),
      throwsA(isA<ExtractionNeedsPassword>().having((e) => e.wrong, 'wrong', isTrue)),
    );
    final good = Directory(p.join(root.path, 'good'))..createSync();
    await ExtractionJob().extractWith7Zip(_sevenZip, archive, good.path, (_) {}, password: 'secret');
    expect(File(p.join(good.path, 'game.txt')).readAsStringSync(), 'hello');
  }, skip: skip);

  test("7-Zip's password errors are recognised, other errors aren't", () {
    expect(sevenZipWantsPassword('ERROR: S:\\a.rar\nCannot open encrypted archive. Wrong password?'), isTrue);
    expect(sevenZipWantsPassword('ERROR: Wrong password : game\\renpy\\warp.py'), isTrue);
    expect(sevenZipWantsPassword('ERROR: a.rar\nCannot open the file as archive'), isFalse);
  });
}
