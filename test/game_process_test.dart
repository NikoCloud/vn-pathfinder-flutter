// #57: a launched game is followed through every process it starts, and
// Stop ends them all. Uses real Windows processes (cmd starting ping).
@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/providers/play_tracker_provider.dart';
import 'package:vn_pathfinder/services/game_process.dart';

void main() {
  test('a child process is followed, and ending the game ends it too', () async {
    final proc = await Process.start('cmd.exe', ['/c', 'ping', '-n', '30', '127.0.0.1'], mode: ProcessStartMode.detached);
    var tree = <int>{proc.pid};
    final born = <int, DateTime>{};
    // Give cmd a moment to start ping.
    for (var i = 0; i < 20 && tree.length < 2; i++) {
      await Future.delayed(const Duration(milliseconds: 150));
      tree = gameProcesses(tree, born: born);
    }
    expect(tree.length, greaterThanOrEqualTo(2), reason: 'cmd and the ping it started');
    expect(windowsOf(tree).dialog, isFalse);

    endProcesses(tree);
    await Future.delayed(const Duration(milliseconds: 500));
    // Windows may already have given those numbers to other programs.
    expect(gameProcesses(tree, born: born), isEmpty);
  });

  test("a stub's game is followed after the stub has exited (#72)", () async {
    // cmd starts a second cmd and exits at once; the second runs ping.
    final since = DateTime.now();
    final stub = await Process.start('cmd.exe', ['/c', 'start', '/b', 'cmd.exe', '/c', 'ping -n 30 127.0.0.1 >nul'],
        mode: ProcessStartMode.detached);
    // Let the stub exit before the first look.
    await Future.delayed(const Duration(milliseconds: 1500));
    final lost = gameProcesses({stub.pid});
    expect(lost, isEmpty, reason: 'the stub has gone, and the old way loses its child');
    final tree = gameProcesses({stub.pid}, seen: {stub.pid}, since: since);
    expect(tree, isNotEmpty, reason: "the stub's child, started after launch");
    endProcesses(tree);
  });

  test("a program from the game's folder counts, however it was started (#72)", () async {
    final dir = Directory.systemTemp.createTempSync('vnpf_game_');
    final exe = File(p.join(dir.path, 'game.exe'));
    File(p.join(Platform.environment['SystemRoot']!, 'System32', 'PING.EXE')).copySync(exe.path);
    final since = DateTime.now();
    await Process.start(exe.path, ['-n', '30', '127.0.0.1'], mode: ProcessStartMode.detached);
    await Future.delayed(const Duration(milliseconds: 500));
    final tree = gameProcesses({}, since: since, folder: dir.path);
    expect(tree, hasLength(1));
    expect(gameProcesses({}, since: since, folder: Directory.systemTemp.createTempSync('vnpf_other_').path), isEmpty);
    endProcesses(tree);
    await Future.delayed(const Duration(milliseconds: 500));
    dir.deleteSync(recursive: true);
  });

  test('a process that has exited is gone from the game', () {
    expect(gameProcesses({999999}), isEmpty);
  });

  test("Ren'Py's error report counts only if written after launch", () {
    final tmp = Directory.systemTemp.createTempSync('vnpf_trace_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final launched = DateTime.now();
    final trace = File(p.join(tmp.path, 'traceback.txt'))..writeAsStringSync('old');
    trace.setLastModifiedSync(launched.subtract(const Duration(hours: 1)));
    expect(renpyErrorReport(tmp.path, launched), isNull);
    trace.setLastModifiedSync(launched.add(const Duration(seconds: 5)));
    expect(renpyErrorReport(tmp.path, launched), trace.path);
  });

  test('a game on a mapped network drive is found under its share name', () {
    String? share(String drive) => drive == 'S:' ? r'\\server\stuff' : null;
    expect(folderSpellings(r'S:\Games\Some Game', shareOf: share), [r's:\games\some game\', r'\\server\stuff\games\some game\']);
    expect(folderSpellings(r'C:\Games\Some Game', shareOf: share), [r'c:\games\some game\']);
  });

  test("a running program without a window isn't taken for a game already open", () async {
    final dir = Directory.systemTemp.createTempSync('vnpf_open_');
    final exe = File(p.join(dir.path, 'game.exe'));
    File(p.join(Platform.environment['SystemRoot']!, 'System32', 'PING.EXE')).copySync(exe.path);
    final since = DateTime.now();
    await Process.start(exe.path, ['-n', '30', '127.0.0.1'], mode: ProcessStartMode.detached);
    await Future.delayed(const Duration(milliseconds: 500));
    expect(runningGameIn([dir.path]), isNull);
    endProcesses(gameProcesses({}, since: since, folder: dir.path));
    await Future.delayed(const Duration(milliseconds: 500));
    dir.deleteSync(recursive: true);
  });
}
