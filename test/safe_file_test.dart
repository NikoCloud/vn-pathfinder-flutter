// Saving in one step, and keeping a file that couldn't be read.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/utils/safe_file.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vnpf_safe'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a save replaces the file whole and leaves no temporary file', () async {
    final f = File(p.join(dir.path, 'sub', 'a.json'));
    writeAtomicSync(f, 'one');
    expect(f.readAsStringSync(), 'one');
    await writeAtomic(f, 'two, longer');
    expect(f.readAsStringSync(), 'two, longer');
    writeAtomicSync(f, '3');
    expect(f.readAsStringSync(), '3');
    expect(dir.listSync(recursive: true).whereType<File>().map((e) => p.basename(e.path)), ['a.json']);
  });

  test('an unreadable file is kept beside it', () {
    final f = File(p.join(dir.path, 'settings.json'))..writeAsStringSync('{broken');
    final line = keepUnreadable(f, const FormatException('x'));
    expect(line, contains('kept a copy'));
    final copies = dir.listSync().where((e) => p.basename(e.path).startsWith('settings.json.unreadable-'));
    expect(copies.single is File, isTrue);
    expect((copies.single as File).readAsStringSync(), '{broken');
  });
}
