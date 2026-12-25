// The Library's tag filter: typing narrows the list, and one tag's spellings
// are one entry. Invented games and tags throughout.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/models/user_data.dart';
import 'package:vn_pathfinder/providers/filter_provider.dart';
import 'package:vn_pathfinder/providers/library_provider.dart';
import 'package:vn_pathfinder/providers/update_provider.dart';
import 'package:vn_pathfinder/widgets/sidebar/filter_panel.dart';

class _Library extends LibraryNotifier {
  _Library(super.ref, List<GameGroup> groups) {
    state = LibraryState(groups: groups);
  }
  @override
  Future<void> scan() async {}
}

class _UserData extends UserDataNotifier {
  _UserData(super.ref, UserData data) : super(initial: data);
  @override
  Future<void> save() async {}
}

GameGroup _game(String key, List<String> tags) => GameGroup(baseKey: key, displayName: key, versions: [
      GameVersion(
        folderName: key,
        folderPath: Directory(key),
        baseKey: key,
        versionStr: '1.0',
        displayName: key,
        localSaveDir: Directory('saves'),
        metadata: {'tags_fetched': tags},
      ),
    ]);

final _games = [
  _game('a', ['Slow Burn', 'mystery', 'space']),
  _game('b', ['slow-burn', 'cooking']),
  _game('c', ['Slow Burn', 'spaceship', 'deep space']),
  for (var i = 0; i < 60; i++) _game('filler$i', ['filler tag ${i.toString().padLeft(2, '0')}']),
];

ProviderContainer _container([UserData ud = const UserData()]) {
  final c = ProviderContainer(overrides: [
    libraryProvider.overrideWith((ref) => _Library(ref, _games)),
    userDataProvider.overrideWith((ref) => _UserData(ref, ud)),
    updateCheckProvider.overrideWith((ref) => UpdateCheckNotifier.seeded(ref)),
    availableUpdatesProvider.overrideWith((ref) => const {}),
  ]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('spellings of a tag are one entry, counted per game', () {
    final tags = libraryTagList(_games, const UserData());
    expect(tags.where((t) => t.key == 'slowburn'), [(key: 'slowburn', label: 'Slow Burn', count: 3)]);
  });

  test('typing finds tags in any spelling, the ones starting with it first', () {
    final tags = libraryTagList(_games, const UserData());
    List<String> find(String q, [List<String> picked = const []]) => [for (final t in findLibraryTags(tags, q, picked)) t.label];
    expect(find('space'), ['space', 'spaceship', 'deep space']);
    expect(find('slow-b'), ['Slow Burn']);
    expect(find('space', ['Space']), ['spaceship', 'deep space'], reason: 'picked ones are gone');
    expect(find('nothing like it'), isEmpty);
  });

  test('a tag matches every spelling, also one saved in a view before', () {
    final c = _container();
    Set<String> shown() => {for (final g in c.read(filteredGroupsProvider)) g.baseKey};
    c.read(filterProvider.notifier).addIncludeTag('slow-burn');
    c.read(filterProvider.notifier).addIncludeTag('Slow Burn');
    expect(c.read(filterProvider).includeTags, ['slow-burn'], reason: 'the same tag');
    expect(shown(), {'a', 'b', 'c'});
    c.read(filterProvider.notifier).addExcludeTag('MYSTERY');
    expect(shown(), {'b', 'c'});
  });

  test("a hidden game's tags aren't listed until hidden games are shown", () {
    final c = _container(const UserData(hidden: {'b'}));
    bool listed() => c.read(allTagsProvider).any((t) => t.label == 'cooking');
    expect(listed(), isFalse);
    c.read(filterProvider.notifier).setShowHidden(true);
    expect(listed(), isTrue);
  });

  testWidgets('type, pick with the keyboard or the mouse, and keep going', (tester) async {
    final c = _container();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: SizedBox(width: 300, child: SingleChildScrollView(child: FilterPanel())))),
    ));
    final box = find.byType(TextField).first;
    expect(find.text('spaceship'), findsNothing, reason: 'nothing listed until the box is used');

    await tester.tap(box);
    await tester.pump();
    expect(find.text('cooking'), findsOneWidget);

    await tester.enterText(box, 'space');
    await tester.pump();
    expect(find.text('cooking'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(c.read(filterProvider).includeTags, ['spaceship']);
    expect(find.text('cooking'), findsOneWidget, reason: 'cleared and ready for the next');

    await tester.enterText(box, 'cook');
    await tester.pump();
    await tester.tap(find.text('cooking'));
    await tester.pump();
    expect(c.read(filterProvider).includeTags, ['spaceship', 'cooking']);

    // Past the rows in sight, the list follows.
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pump();
    expect(find.text('filler tag 19'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('filler tag 19'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
