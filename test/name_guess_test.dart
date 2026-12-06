// A game whose files call it by a short form (AOSM, RGC): the full name is
// looked for in the names already found, then in the game's own text, and
// only a match two sources agree on counts as confirmed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/renpy_local.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('vnp_names_'));
  tearDown(() => root.deleteSync(recursive: true));

  Directory game(String name, Map<String, String> scripts) {
    final d = Directory(p.join(root.path, name));
    for (final e in scripts.entries) {
      File(p.join(d.path, 'game', e.key))
        ..createSync(recursive: true)
        ..writeAsStringSync(e.value);
    }
    return d;
  }

  test('what looks like a short form', () {
    for (final n in ['AOSM', 'RGC', 'H4H', 'LbtW', 'MNDLsr', 'BT']) {
      expect(looksAbbreviated(n), isTrue, reason: n);
    }
    for (final n in ['Kruz', 'DYNASTY', 'DESIRIUM', 'devLOVE', 'Agent17', 'My Game', 'A']) {
      expect(looksAbbreviated(n), isFalse, reason: n);
    }
  });

  test('a known name that spells it is confirmed without opening the game', () {
    final g = expandAbbreviation(Directory(p.join(root.path, 'missing')), 'BT', knownNames: ['Beauty_and_the_Thug']);
    expect(g?.name, 'Beauty and the Thug');
    expect(g?.confidence, 'confirmed');
    expect(g?.filesRead, 0);
    expect(expandAbbreviation(Directory(root.path), 'H4H', knownNames: ['Heading for Home'])?.name, 'Heading for Home');
  });

  test('in the game text: confirmed when it shares a word with a known name', () {
    final d = game('RGC', {
      'script.rpy': 'label start:\n    "Welcome to the {b}Rhinestone Gentlemen\'s Club{/b}!"\n',
    });
    final g = expandAbbreviation(d, 'RGC', knownNames: ['Rhinestone GC']);
    expect(g?.name, "Rhinestone Gentlemen's Club");
    expect(g?.confidence, 'confirmed');
    expect(g?.source, 'game text');
  });

  test('a clear winner is likely, a single sighting a guess, a lowercase start nothing', () {
    final many = game('AOSM', {
      'script.rpy': '${'    "Anal Only Sex Mania!"\n' * 4}    "A O S M"\n',
    });
    final g = expandAbbreviation(many, 'AOSM');
    expect((g?.name, g?.confidence), ('Anal Only Sex Mania', 'likely'));

    final once = game('FTV', {'script.rpy': '    "Find The Village"\n'});
    expect(expandAbbreviation(once, 'FTV')?.confidence, 'guess');

    final none = game('WVM', {'script.rpy': '    "Go out with Veronica and make up"\n'});
    expect(expandAbbreviation(none, 'WVM'), isNull);
  });

  test("a name that isn't a short form is left alone", () {
    expect(expandAbbreviation(Directory(root.path), 'My New Daughter\'s Lover', knownNames: ['MNDL']), isNull);
  });
}
