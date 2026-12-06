// Local fetch: a game that puts its version in its own name ("The Beauty
// Field.4.2b") gets the name without it, but only when it's the version the
// app already knows, and never a plain number that may be part of the name.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/renpy_local.dart';

void main() {
  test('the known version comes off the end of the name', () {
    expect(titleWithoutVersion('The Beauty Field.4.2b', ['0.4.2b']), 'The Beauty Field');
    expect(titleWithoutVersion('Game v0.3', ['0.3']), 'Game');
    expect(titleWithoutVersion('Game 0.3', ['v0.3']), 'Game');
    expect(titleWithoutVersion('Game - 1.0', [null, '1.0']), 'Game', reason: "the folder's version counts too");
    expect(titleWithoutVersion('Game v2', ['2']), 'Game');
  });

  test('anything else stays', () {
    expect(titleWithoutVersion('My Game 2', ['0.2']), 'My Game 2', reason: 'a plain number may be the name');
    expect(titleWithoutVersion('Season 2', ['2']), 'Season 2');
    expect(titleWithoutVersion('Agent17', ['0.25.9']), 'Agent17');
    expect(titleWithoutVersion('Game 0.4', ['0.3']), 'Game 0.4', reason: 'not the version the app knows');
    expect(titleWithoutVersion('1.0', ['1.0']), '1.0', reason: 'nothing would be left');
  });
}
