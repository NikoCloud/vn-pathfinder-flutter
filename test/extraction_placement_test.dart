// #68: whatever layout an archive has, extracting it ends in one tidy game
// folder next to it. Archives are built in a temp folder; nothing touches a
// real library or the app's data.
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/extraction_placement.dart';
import 'package:vn_pathfinder/services/extraction_service.dart';
import 'package:vn_pathfinder/services/game_detect.dart';

const _sevenZip = r'C:\Program Files\7-Zip\7z.exe';
final _has7Zip = File(_sevenZip).existsSync();

/// The files of a small Ren'Py game, under [prefix].
Map<String, String> renpyGame([String prefix = '']) => {
      '${prefix}Game.exe': 'exe',
      '${prefix}Game.py': 'py',
      '${prefix}game/script.rpy': 'label start: pass',
      '${prefix}renpy/bootstrap.py': '',
      '${prefix}lib/py3-windows-x86_64/python.exe': '',
    };

void main() {
  late Directory temp;
  late Directory library;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('vnp_place');
    library = Directory(p.join(temp.path, 'library'))..createSync();
  });
  tearDown(() => temp.deleteSync(recursive: true));

  String zip(String name, Map<String, String> files, {String? into}) {
    final archive = Archive();
    files.forEach((path, text) => archive.addFile(ArchiveFile.bytes(path, Uint8List.fromList(text.codeUnits))));
    final path = p.join(into ?? library.path, name);
    File(path).writeAsBytesSync(ZipEncoder().encode(archive));
    return path;
  }

  Future<void> unpackZip(String archive, String dest) => ExtractionJob().extractZip(archive, dest, (_) {});

  /// What the name planner was given, per extraction.
  final hints = <String?>[];
  setUp(hints.clear);
  String nameFor(String? inner) {
    hints.add(inner);
    return 'Game-1.0';
  }

  Future<String> place(String archive, {String? previous, Future<void> Function(String, String)? unpack}) =>
      extractAndPlace(archive, unpack: unpack ?? unpackZip, nameFor: nameFor, previous: previous);

  /// Every path under [dir], relative and with forward slashes, sorted.
  List<String> tree(String dir) => Directory(dir)
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => p.relative(f.path, from: dir).replaceAll(r'\', '/'))
      .toList()
    ..sort();

  /// Nothing left in the library but the archives and [folders].
  void onlyLeft(List<String> folders) {
    final dirs = library.listSync().whereType<Directory>().map((d) => p.basename(d.path)).toList()..sort();
    expect(dirs, folders..sort(), reason: 'no staging folder or stray folder is left behind');
  }

  test('1. loose files go into one new folder', () async {
    final target = await place(zip('Game-1.0.zip', renpyGame()));
    expect(p.basename(target), 'Game-1.0');
    expect(tree(target), contains('game/script.rpy'));
    expect(tree(target), contains('Game.exe'));
    expect(hints, [null]);
    onlyLeft(['Game-1.0']);
  });

  test("a .vnpf folder inside the archive is dropped; the app's own data is kept on update", () async {
    final target = await place(zip('Game-1.0.zip', {
      ...renpyGame('Game/'),
      'Game/.vnpf/metadata.json': '{"launch_arguments":"-evil"}',
    }));
    expect(tree(target).where((f) => f.startsWith('.vnpf/')), isEmpty);
    File(p.join(target, '.vnpf', 'metadata.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"title":"Mine"}');
    await place(zip('Game-1.0.zip', {...renpyGame('Game/'), 'Game/.vnpf/metadata.json': '{}'}), previous: target);
    expect(File(p.join(target, '.vnpf', 'metadata.json')).readAsStringSync(), '{"title":"Mine"}');
  });

  test('2. one folder with everything inside is lifted out', () async {
    final target = await place(zip('Game.zip', renpyGame('Game-1.0-pc/')));
    expect(tree(target), contains('Game.exe'));
    expect(Directory(p.join(target, 'Game-1.0-pc')).existsSync(), isFalse);
    expect(hints, ['Game-1.0-pc']);
    onlyLeft(['Game-1.0']);
  });

  test('3. a readme beside the folder goes inside it, and the game\'s own readme keeps its name', () async {
    final target = await place(zip('Game.zip', {
      ...renpyGame('Game-0.3/'),
      'Game-0.3/readme.txt': 'inner',
      'readme.txt': 'outer',
      'Developer page.url': '[InternetShortcut]',
    }));
    expect(tree(target), containsAll(['Game.exe', 'readme.txt', 'readme (2).txt', 'Developer page.url']));
    expect(File(p.join(target, 'readme.txt')).readAsStringSync(), 'inner');
    expect(File(p.join(target, 'readme (2).txt')).readAsStringSync(), 'outer');
    onlyLeft(['Game-1.0']);
  });

  test('4. two wrapper levels are both lifted', () async {
    final target = await place(zip('Game.zip', renpyGame('Game/Game-1.0-pc/')));
    expect(tree(target), contains('game/script.rpy'));
    expect(hints, ['Game-1.0-pc']);
    onlyLeft(['Game-1.0']);
  });

  test('5. an archive inside the archive is extracted too, and goes away', () async {
    final innerDir = Directory(p.join(temp.path, 'build'))..createSync();
    final inner = zip('Game-1.0-pc.zip', renpyGame('Game-1.0-pc/'), into: innerDir.path);
    final outer = Archive()
      ..addFile(ArchiveFile.bytes('Game-1.0/Game-1.0-pc.zip', File(inner).readAsBytesSync()))
      ..addFile(ArchiveFile.bytes('Game-1.0/password and links.txt', Uint8List.fromList('hi'.codeUnits)));
    final outerPath = p.join(library.path, 'Game-1.0.zip');
    File(outerPath).writeAsBytesSync(ZipEncoder().encode(outer));

    final target = await place(outerPath);
    expect(tree(target), containsAll(['Game.exe', 'game/script.rpy', 'password and links.txt']));
    expect(tree(target).where((f) => f.endsWith('.zip')), isEmpty);
    expect(hints, ['Game-1.0-pc']);
    onlyLeft(['Game-1.0']);
  });

  test('5b. inner archive of loose files: named from the inner archive', () async {
    final innerDir = Directory(p.join(temp.path, 'build'))..createSync();
    final inner = zip('Game-1.0-pc.zip', renpyGame(), into: innerDir.path);
    final outer = Archive()..addFile(ArchiveFile.bytes('Game-1.0-pc.zip', File(inner).readAsBytesSync()));
    final outerPath = p.join(library.path, 'Game.zip');
    File(outerPath).writeAsBytesSync(ZipEncoder().encode(outer));

    final target = await place(outerPath);
    expect(tree(target), contains('Game.exe'));
    expect(hints, ['Game-1.0-pc']);
  });

  test('5c. password on both levels (7-Zip): the outer one\'s password opens the inner one', () async {
    final build = Directory(p.join(temp.path, 'build'))..createSync();
    renpyGame('Game-1.0-pc/').forEach((path, text) {
      File(p.join(build.path, path))
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    });
    final innerZip = p.join(temp.path, 'Game-1.0-pc.zip');
    expect((await Process.run(_sevenZip, ['a', '-tzip', '-psecret', innerZip, 'Game-1.0-pc'], workingDirectory: build.path)).exitCode, 0);
    final outer = p.join(library.path, 'Game-1.0.7z');
    expect((await Process.run(_sevenZip, ['a', '-psecret', '-mhe=on', outer, innerZip])).exitCode, 0);

    // Like the Archive screen: ZIPs in the app, a password goes to 7-Zip,
    // and a password that worked once is tried first.
    final asked = <String>[];
    final known = <String>[];
    Future<void> unpack(String archive, String dest) async {
      final job = ExtractionJob();
      if (archive.endsWith('.zip')) {
        try {
          return await job.extractZip(archive, dest, (_) {});
        } on ExtractionNeedsPassword {
          Directory(dest)
            ..deleteSync(recursive: true)
            ..createSync();
        }
      }
      try {
        await job.extractWith7Zip(_sevenZip, archive, dest, (_) {}, password: known.isEmpty ? '' : known.last);
      } on ExtractionNeedsPassword {
        asked.add(p.basename(archive));
        known.add('secret');
        await job.extractWith7Zip(_sevenZip, archive, dest, (_) {}, password: 'secret');
      }
    }

    final target = await place(outer, unpack: unpack);
    expect(tree(target), containsAll(['Game.exe', 'game/script.rpy']));
    expect(asked, ['Game-1.0.7z'], reason: 'asked once, for the outer archive');
    onlyLeft(['Game-1.0']);
  }, skip: _has7Zip ? false : '7-Zip is not installed');

  test('6. extracting again updates the same folder', () async {
    final archive = zip('Game.zip', {...renpyGame('Game-1.0/'), 'Game-1.0/game/script.rpy': 'new'});
    final first = await place(archive);
    File(p.join(first, 'game', 'script.rpy')).writeAsStringSync('old');
    File(p.join(first, 'game', 'saves', 'my.save')).createSync(recursive: true);

    final second = await place(archive, previous: first);
    expect(second, first);
    expect(File(p.join(first, 'game', 'script.rpy')).readAsStringSync(), 'new');
    expect(File(p.join(first, 'game', 'saves', 'my.save')).existsSync(), isTrue, reason: 'saves are never removed');
    onlyLeft(['Game-1.0']);
  });

  test('7. __MACOSX, Thumbs.db and desktop.ini are dropped, and don\'t stop the folder being lifted', () async {
    final target = await place(zip('Game.zip', {
      ...renpyGame('Game-1.0/'),
      '__MACOSX/Game-1.0/._Game.exe': '',
      'Thumbs.db': '',
      'desktop.ini': '',
      'Game-1.0/Thumbs.db': '',
    }));
    final files = tree(target);
    expect(files, contains('Game.exe'));
    expect(files.where((f) => f.contains('__MACOSX') || f == 'desktop.ini' || f == 'Thumbs.db'), isEmpty);
    onlyLeft(['Game-1.0']);
  });

  test('8. another game\'s folder with the same name is left alone: -dup2, then -dup3', () async {
    Directory(p.join(library.path, 'Game-1.0')).createSync();
    File(p.join(library.path, 'Game-1.0', 'mine.txt')).writeAsStringSync('keep');
    final a = await place(zip('A.zip', renpyGame()));
    final b = await place(zip('B.zip', renpyGame()));
    expect(p.basename(a), 'Game-1.0-dup2');
    expect(p.basename(b), 'Game-1.0-dup3');
    expect(tree(p.join(library.path, 'Game-1.0')), ['mine.txt']);
  });

  test('a Unity game with one folder is not taken for a wrapper', () async {
    final target = await place(zip('Game.zip', {'Game.exe': '', 'UnityPlayer.dll': '', 'Game_Data/level0': ''}));
    expect(tree(target), ['Game.exe', 'Game_Data/level0', 'UnityPlayer.dll']);
  });

  test('a lone game/ folder (a patch or a game without its engine) keeps its structure', () async {
    final target = await place(zip('Patch.zip', {'game/patch.rpy': ''}));
    expect(tree(target), ['game/patch.rpy']);
  });

  test('a failed extraction leaves nothing behind', () async {
    final archive = zip('Game.zip', renpyGame());
    await expectLater(
      place(archive, unpack: (a, dest) async {
        File(p.join(dest, 'half.bin')).writeAsStringSync('x');
        throw 'disk full';
      }),
      throwsA('disk full'),
    );
    onlyLeft([]);
  });

  test('a ZIP with a password is noticed, not unpacked to scrambled files', () async {
    final src = Directory(p.join(temp.path, 'src'))..createSync();
    File(p.join(src.path, 'a.txt')).writeAsStringSync('secret stuff');
    final archive = p.join(temp.path, 'locked.zip');
    expect((await Process.run(_sevenZip, ['a', '-tzip', '-psecret', archive, 'a.txt'], workingDirectory: src.path)).exitCode, 0);
    final dest = Directory(p.join(temp.path, 'out'))..createSync();
    await expectLater(unpackZip(archive, dest.path), throwsA(isA<ExtractionNeedsPassword>()));
  }, skip: _has7Zip ? false : '7-Zip is not installed');

  test('the placed game is found by the library scan', () async {
    await place(zip('Game.zip', renpyGame('Game/Game-1.0-pc/')));
    final found = searchLibrary(library).games.map((g) => p.basename(g.$1.path)).toList();
    expect(found, ['Game-1.0']);
  });

  test('chooseTarget reuses the earlier folder and skips taken names', () {
    Directory(p.join(library.path, 'X')).createSync();
    expect(chooseTarget(library.path, 'Y'), p.join(library.path, 'Y'));
    expect(chooseTarget(library.path, 'X'), p.join(library.path, 'X-dup2'));
    expect(chooseTarget(library.path, 'X', previous: p.join(library.path, 'X')), p.join(library.path, 'X'));
  });
}
