// #55: progress (where a save is) and completion (lines ever read).
// Checked by hand on a real game too: Baking with Chocolate 0.07 reads
// 99.8% complete, and its saves land in the chapters they were made in.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/read_progress.dart';
import 'package:vn_pathfinder/services/renpy_local.dart' show menuChoice;
import 'package:vn_pathfinder/services/version_records.dart';

void main() {
  // Ten lines in two scenes, ids script.rpy|100|1..10, and a menu choice.
  final record = VersionRecord(version: '0.5', media: const {}, lines: [
    for (var i = 1; i <= 10; i++) RecordLine(i <= 5 ? 'day1' : 'day2', 'e', 'line $i', 'game/script.rpy|100|${i * 10}'),
    const RecordLine('day2', menuChoice, 'Go left'),
  ]);

  test('completion counts lines ever seen, not menu choices', () {
    final r = measureProgress(record, {'game/script.rpy|100|10', 'game/script.rpy|100|20', 'other|1|1'});
    expect(r.total, 10);
    expect(r.read, 2);
    expect(r.completion, 0.2);
    expect(r.left, 8);
    expect(r.progress, isNull, reason: 'no save');
  });

  test('progress is where the save stopped, with its scene', () {
    final r = measureProgress(record, const {}, saveKey: 'game/script.rpy|100|70');
    expect(r.progress, 0.7);
    expect(r.scene, 'day2');
  });

  test('a save on a statement that is not a line: the last line before it in the same compile', () {
    expect(measureProgress(record, const {}, saveKey: 'game/script.rpy|100|35').progress, 0.3);
    expect(measureProgress(record, const {}, saveKey: 'game/script.rpy|999|35').progress, isNull,
        reason: 'serial numbers only compare within one compile');
    expect(measureProgress(record, const {}, saveKey: 'day2').progress, 0.6, reason: 'a label: its first line');
    expect(measureProgress(record, const {}, saveKey: 'nowhere').progress, isNull);
  });

  test('the furthest save, and a game that does not run in one line', () {
    final r = measureProgress(
      record,
      {for (var i = 1; i <= 10; i++) 'game/script.rpy|100|${i * 10}'},
      saveKey: 'game/script.rpy|100|10',
      otherSaveKeys: ['game/script.rpy|100|40', 'game/script.rpy|100|20'],
    );
    expect(r.progress, 0.1);
    expect(r.furthest, 0.4);
    expect(r.furthestScene, 'day1');
    expect(r.notLinear, isTrue, reason: 'all read, saves at 40%');
    final linear = measureProgress(record, {'game/script.rpy|100|10'}, saveKey: 'game/script.rpy|100|10');
    expect(linear.notLinear, isFalse);
  });
}
