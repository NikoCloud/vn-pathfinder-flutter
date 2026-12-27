// #69: tag scores from the library, and Home's order from them.
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/tag_scores.dart';

void main() {
  // 10 tagged games: 9 with "vanilla", 6 with "corruption", 1 with "ntr".
  // Two favourites, both "corruption". One untagged game doesn't count.
  final library = [
    for (var i = 0; i < 10; i++) [if (i < 9) 'Vanilla' else 'other', if (i < 6) 'corruption', if (i == 0) 'NTR'],
    <String>[],
  ];
  final favourites = [
    ['vanilla', 'Corruption'],
    ['Corruption'],
  ];

  test('the base is 5 × the share of tagged library games', () {
    final s = TagScores.build(library: library);
    expect(s.libraryTotal, 10, reason: 'untagged games are left out');
    expect(s.score('vanilla').base, closeTo(4.5, 1e-9));
    expect(s.score('corruption').base, closeTo(3.0, 1e-9));
    expect(s.score('ntr').base, closeTo(0.5, 1e-9));
    expect(s.score('unknown').total, 0);
  });

  test('favourites add up to 1, a starred tag adds 2, a watched game counts half', () {
    final s = TagScores.build(
      library: library,
      favourites: favourites,
      watching: [['NTR'], ['ntr', 'vanilla']],
      starredTags: ['N.T.R'],
    );
    final ntr = s.score('ntr');
    expect(ntr.favourite, 0);
    // 10 library games and 2 watched ones make 11.
    expect(ntr.base, closeTo(5 * 1 / 11, 1e-9));
    expect(ntr.watching, closeTo(5 * 1 / 11, 1e-9));
    expect(ntr.star, 2);
    expect(ntr.total, closeTo(10 / 11 + 2, 1e-9));
    expect(s.score('corruption').favourite, closeTo(1.0, 1e-9));
    expect(s.score('vanilla').favourite, closeTo(0.5, 1e-9));
    expect(s.score('vanilla').watching, closeTo(2.5 / 11, 1e-9));
  });

  test('a game you only watch never lifts a tag above one you have (#84)', () {
    for (final size in [1, 5, 300]) {
      final s = TagScores.build(
        library: [
          ['mine'],
          for (var i = 1; i < size; i++) ['other'],
        ],
        watching: [['theirs']],
      );
      expect(s.score('theirs').total, lessThan(s.score('mine').total), reason: '$size games');
      expect(s.score('theirs').total, greaterThan(0));
    }
  });

  test('spellings merge, and the label is the library\'s most common one', () {
    final s = TagScores.build(library: [
      ['Big Ass'],
      ['big-ass'],
      ['big ass'],
    ]);
    expect(s.all().single.label, 'big ass');
    expect(s.score('bigass').base, 5);
  });

  test('a game scores the average of its best 10 tags', () {
    final s = TagScores.build(library: library);
    expect(s.game(['vanilla', 'corruption']).value, closeTo(3.75, 1e-9));
    expect(s.game(['vanilla']).value, closeTo(4.5, 1e-9), reason: 'few tags are not punished');
    // 40 weak tags can't beat one strong one.
    final many = s.game(['vanilla', for (var i = 0; i < 40; i++) 'tag$i']);
    expect(many.tags.length, 10);
    expect(many.value, closeTo(0.45, 1e-9));
    expect(s.game(const []).value, 0);
  });

  test('a library game is scored without counting itself', () {
    final s = TagScores.build(library: [
      ['rare'],
      ['common'],
      ['common'],
    ]);
    expect(s.game(['rare']).value, closeTo(5 / 3, 1e-9));
    expect(s.game(['rare'], leaveOut: true).value, 0, reason: 'only this game has it');
    expect(s.game(['common'], leaveOut: true).value, closeTo(2.5, 1e-9));
  });

  test('the reason names the best tags, starred ones with a star', () {
    final s = TagScores.build(library: library, starredTags: ['ntr']);
    expect(s.game(['NTR', 'vanilla', 'corruption', 'other']).reason(), 'Matches: vanilla, corruption, ★ ntr');
    expect(TagScores.build(library: library).game(['unknown']).reason(), isNull);
  });

  test('ranking keeps date order for equal scores', () {
    final ranked = rankByScore(['a', 'b', 'c', 'd'], (x) => x == 'c' ? 2.0 : 1.0);
    expect(ranked, ['c', 'a', 'b', 'd']);
  });
}
