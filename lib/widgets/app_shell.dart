import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'common/shell_focus.dart';
import 'common/toast_overlay.dart';
import 'common/scraping_webview.dart';
import '../theme.dart';
import '../providers/feed_images_provider.dart';
import '../providers/filter_provider.dart';
import '../providers/library_provider.dart';
import '../providers/remote_play_provider.dart';
import '../providers/play_tracker_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/shell_provider.dart';
import '../screens/home_screen.dart';
import '../screens/library_screen.dart';
import '../screens/archive_screen.dart';
import '../screens/feed_screen.dart';
import '../screens/stats_screen.dart';
import '../providers/app_update_provider.dart';
import '../services/tray_service.dart';
import 'modals/help_modal.dart';
import 'modals/settings_modal.dart';
import 'common/art.dart';
import 'common/finder.dart';
import 'game/game_page.dart';
import 'get/download_dock.dart';
import 'title_bar.dart';
import 'crash_report_prompt.dart';
import 'loading_screen.dart';
import 'tutorial_overlay.dart';
import 'whats_new_overlay.dart';

/// Looks once per run for a newer VN Pathfinder (Settings → Update Checks).
/// A newer one shows as the Update button in the title bar.
final _appUpdateCheckProvider = Provider<void>((ref) {
  Future.microtask(() => ref.read(appUpdateProvider.notifier).checkOnStartup());
});

final _pruneFeedImagesProvider = FutureProvider<void>((ref) => FeedImageCache.prune());

/// Picks up a game that was already open when the app started, once the
/// library is known.
final _alreadyRunningProvider = Provider<void>((ref) {
  var looked = false;
  ref.listen(libraryProvider.select((s) => s.groups.isNotEmpty), (_, loaded) {
    if (!loaded || looked) return;
    looked = true;
    Future.microtask(() => ref.read(playTrackerProvider.notifier).adoptRunning());
  }, fireImmediately: true);
});

class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  /// Up and down arrows move through the game list.
  bool _moveSelection(WidgetRef ref, int step) {
    if (ref.read(gamePageProvider) != null) return false;
    if (ref.read(activeTabProvider) != AppTab.library || !ref.read(libraryDetailsProvider)) return false;
    final groups = ref.read(filteredGroupsProvider);
    if (groups.isEmpty) return false;
    final current = groups.indexWhere((g) => g.baseKey == ref.read(libraryProvider).selectedBaseKey);
    final next = current < 0 ? 0 : (current + step).clamp(0, groups.length - 1);
    ref.read(libraryProvider.notifier).select(groups[next].baseKey);
    return true;
  }

  bool _playSelected(WidgetRef ref) {
    if (ref.read(gamePageProvider) != null || ref.read(activeTabProvider) != AppTab.library) return false;
    final group = ref.read(libraryProvider).selectedGroup;
    final version = group?.latestVersion;
    if (group == null || version == null) return false;
    ref.read(playTrackerProvider.notifier).launch(version, group.baseKey);
    return true;
  }

  /// Nothing but the window itself has focus: the list keys are free.
  bool _onList() => FocusManager.instance.primaryFocus == shellFocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(libraryScanProvider); // activates auto-scan listener
    ref.watch(_appUpdateCheckProvider);
    ref.watch(_pruneFeedImagesProvider);
    ref.watch(_alreadyRunningProvider);
    ref.watch(remotePlayProvider.select((s) => s.status)); // starts remote play with the app when it's on
    TrayService.instance.setEnabled(ref.watch(settingsProvider.select((s) => s.minimizeToTray)));
    final tab = ref.watch(activeTabProvider);
    final page = ref.watch(gamePageProvider);

    void toggleDiscreet() {
      final notifier = ref.read(settingsProvider.notifier);
      notifier.setDiscreet(!ref.read(settingsProvider).discreet);
    }

    // Keys for the whole window. Arrows and Enter act on the game list only
    // while nothing else has focus, so they still move between and choose
    // the focused controls everywhere else (#32); keys a shortcut doesn't
    // use carry on to the rest of the app.
    final bindings = <ShortcutActivator, bool Function()>{
      const SingleActivator(LogicalKeyboardKey.f1): () {
        showHelpModal(context);
        return true;
      },
      const SingleActivator(LogicalKeyboardKey.comma, control: true): () {
        showSettingsModal(context);
        return true;
      },
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
        ref.read(finderOpenProvider.notifier).state = true;
        return true;
      },
      const SingleActivator(LogicalKeyboardKey.keyD, control: true, shift: true): () {
        toggleDiscreet();
        return true;
      },
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _onList() && _moveSelection(ref, 1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _onList() && _moveSelection(ref, -1),
      const SingleActivator(LogicalKeyboardKey.enter): () => _onList() && _playSelected(ref),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (ref.read(gamePageProvider) == null) return false;
        ref.read(gamePageProvider.notifier).state = null;
        shellFocus.requestFocus();
        return true;
      },
    };

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
        for (final b in bindings.entries) {
          if (b.key.accepts(event, HardwareKeyboard.instance)) return b.value() ? KeyEventResult.handled : KeyEventResult.ignored;
        }
        return KeyEventResult.ignored;
      },
      child: Focus(
        focusNode: shellFocus,
        autofocus: true,
        child: Scaffold(
          backgroundColor: AppColors.bgPrimary,
          body: Stack(
            children: [
              const Positioned.fill(child: AmbientLayer()),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AppTitleBar(),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Offstage while a game page is open, so a tab keeps
                        // its filters and scroll position behind it.
                        Offstage(
                          offstage: page != null,
                          child: IndexedStack(
                            index: tab.index,
                            sizing: StackFit.expand,
                            children: const [
                              HomeScreen(),
                              LibraryScreen(),
                              ArchiveScreen(),
                              FeedScreen(),
                              StatsScreen(),
                            ],
                          ),
                        ),
                        if (page != null) Positioned.fill(child: GamePage(target: page)),
                      ],
                    ),
                  ),
                ],
              ),
              const LoadingScreen(),
              Positioned(
                right: 18,
                bottom: 16,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: const [DownloadDock(), ToastOverlay()],
                ),
              ),
              const Finder(),
              const TutorialOverlay(),
              const WhatsNewOverlay(),
              const CrashReportPrompt(),
              const ScrapingWebView(),
            ],
          ),
        ),
      ),
    );
  }
}
