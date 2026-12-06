// Cleaning the name a game's files give it (#74), on names from a real
// library and what their owner says each game is called.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/title_clean.dart';

void main() {
  String clean(String raw, [String folder = '', List<String?> versions = const []]) =>
      cleanTitle(raw, folderTitle: folder, versions: versions).title;

  test('the part of a dashed name the folder names; release words, dates, studios and days come off', () {
    expect(clean('HNY 2026 - Booty call - beta', 'Bootycall'), 'Booty call');
    expect(clean('Dirty Fame - Vixwood Games', 'Dirty Fame'), 'Dirty Fame');
    expect(clean('The motel - December2023', 'Themotel'), 'The motel');
    expect(clean('Oh Daddy - Season 01 Final', 'Oh Daddy'), 'Oh Daddy');
    expect(clean('Money or Morals - Day 4.5', 'Mor M'), 'Money or Morals');
    expect(clean('The Sin Within - 0.5.2', 'The Sin Within', ['0.5.2']), 'The Sin Within');
  });

  test('"by Someone", seasons, versions and chapters at the end', () {
    expect(clean('Emma and Daddy by Sojourner', 'Emmaand Daddy'), 'Emma and Daddy');
    expect(clean('Stand by Me', 'Standby Me'), 'Stand by Me', reason: 'the folder has it');
    expect(clean('Friends in Need Season One v0.95 Beta', 'Friendsin Need Season One.v.0.95b', ['0.95b']), 'Friends in Need');
    expect(clean('Light of my Life Season 2', 'Lightofmy Life S2'), 'Light of my Life');
    expect(clean('Season of Love'), 'Season of Love', reason: 'Season starts the name');
    expect(clean('SurvivingMyFamilyCh2Pt1', 'Surviving My Family'), 'Surviving My Family');
    expect(clean('Living with My Mom Chapter 2'), 'Living with My Mom');
    expect(clean('Forbidden Thoughts: Chapter 2'), 'Forbidden Thoughts');
    expect(clean("Molly's Life 2.0", "Molly's Life 2"), "Molly's Life 2");
    expect(clean('Game 1.0', 'Game'), 'Game');
  });

  test('names that are right stay as they are', () {
    for (final n in [
      'Kruz CITY',
      'Persona 4',
      'Cyberpunk 2077',
      "My New Daughter's Lover: Second Round!",
      'DYNASTY',
      'AOSM',
      'devLOVE',
      'Agent17',
      'My Game 2',
      'fHeartbreaker',
    ]) {
      expect(clean(n, n), n);
      expect(cleanTitle(n, folderTitle: n).changes, isEmpty, reason: n);
    }
  });

  test('every change is listed', () {
    final c = cleanTitle('HNY 2026 - Booty call - beta', folderTitle: 'Bootycall');
    expect(c.changes, ['removed "HNY 2026", "beta"']);
    expect(cleanTitle('SurvivingMyFamilyCh2Pt1').changes, ['words split', 'removed "Ch2Pt1"']);
  });
}
