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
    // Give cmd a moment to start ping.
    for (var i = 0; i < 20 && tree.length < 2; i++) {
      await Future.delayed(const Duration(milliseconds: 150));
      tree = gameProcesses(tree);
    }
    expect(tree.length, greaterThanOrEqualTo(2), reason: 'cmd and the ping it started');
    expect(windowsOf(tree).dialog, isFalse);

    endProcesses(tree);
    await Future.delayed(const Duration(milliseconds: 500));
    expect(gameProcesses(tree), isEmpty);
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
}
