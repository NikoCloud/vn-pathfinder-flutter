// The What's new screen: once per version, after the tour on a first run,
// and the bundled changelog Settings → About shows.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/providers/library_provider.dart';
import 'package:vn_pathfinder/providers/settings_provider.dart';
import 'package:vn_pathfinder/services/whats_new.dart';
import 'package:vn_pathfinder/widgets/common/release_notes.dart';
import 'package:vn_pathfinder/widgets/tutorial_overlay.dart';
import 'package:vn_pathfinder/widgets/whats_new_overlay.dart';

class _Settings extends SettingsNotifier {
  _Settings(AppSettings s) {
    state = s;
  }
  @override
  Future<void> save() async {}
}

class _Library extends LibraryNotifier {
  _Library(super.ref) {
    state = const LibraryState(groups: [GameGroup(baseKey: 'real', displayName: 'Real')]);
  }
}

void main() {
  Future<ProviderContainer> pump(WidgetTester t, AppSettings s, {Size size = const Size(1280, 900)}) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    final c = ProviderContainer(overrides: [
      settingsProvider.overrideWith((ref) => _Settings(s)),
      libraryProvider.overrideWith((ref) => _Library(ref)),
    ]);
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: Stack(fit: StackFit.expand, children: [TutorialOverlay(), WhatsNewOverlay()]))),
    ));
    await t.pump();
    return c;
  }

  testWidgets('after an update it opens once, and Got it closes it', (t) async {
    final c = await pump(t, const AppSettings(tutorialDone: true, libraryDirs: [r'D:\Games']));
    expect(find.text(currentWhatsNew.headline), findsOneWidget);
    expect(c.read(settingsProvider).whatsNewSeen, currentWhatsNew.id);
    await t.tap(find.text('Got it'));
    await t.pump();
    expect(find.text(currentWhatsNew.headline), findsNothing);
  });

  testWidgets('fits the smallest window', (t) async {
    await pump(t, const AppSettings(tutorialDone: true, libraryDirs: [r'D:\Games']), size: const Size(960, 600));
    expect(find.text(currentWhatsNew.headline), findsOneWidget);
    expect(find.text('Got it').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('stays closed once seen', (t) async {
    await pump(t, AppSettings(tutorialDone: true, libraryDirs: const [r'D:\Games'], whatsNewSeen: currentWhatsNew.id));
    expect(find.text(currentWhatsNew.headline), findsNothing);
  });

  testWidgets('a first run starts with the tour, and What\'s new follows it', (t) async {
    await pump(t, const AppSettings());
    expect(find.text('Welcome to VN Pathfinder'), findsOneWidget);
    expect(find.text(currentWhatsNew.headline), findsNothing);
    await t.tap(find.text('Tour first'));
    await t.pump();
    await t.tap(find.text('Skip tour'));
    await t.pump();
    expect(find.text(currentWhatsNew.headline), findsOneWidget);
  });

  testWidgets('Take the tour goes from What\'s new to the tour', (t) async {
    final c = await pump(t, const AppSettings(tutorialDone: true, libraryDirs: [r'D:\Games']));
    await t.tap(find.text('Take the tour'));
    await t.pump();
    expect(find.text(currentWhatsNew.headline), findsNothing);
    expect(c.read(tutorialProvider), 0);
    // Ending that tour doesn't bring What's new back: it was seen.
    c.read(tutorialProvider.notifier).finish();
    await t.pump();
    expect(find.text(currentWhatsNew.headline), findsNothing);
  });

  test('the changelog splits into versions, newest first', () {
    final s = changelogSections('# Changelog\n\nIntro.\n\n## Unreleased\n\n- **New.** Thing\n\n## 1.0 - 2026-01-01\n\n- Old\n');
    expect(s.map((x) => x.title), ['Unreleased', '1.0 - 2026-01-01']);
    expect(s.first.body, '- **New.** Thing');
  });

  testWidgets('the app ships its changelog', (t) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final sections = await t.runAsync(() => c.read(changelogProvider.future));
    expect(sections, isNotEmpty);
    expect(sections!.any((s) => s.title.startsWith('2.0.0-beta.3.2')), isTrue);
  });

  test('bold and code stay, links show their text', () {
    final spans = inlineSpans('**Bold.** see [Releases](https://x) and `code`');
    expect(spans.map((s) => (s as TextSpan).text).join(), 'Bold. see Releases and code');
    expect((spans.first as TextSpan).style?.fontWeight, FontWeight.w600);
  });
}
