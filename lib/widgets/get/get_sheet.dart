import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_windows/webview_windows.dart';
import '../../models/feed_item.dart';
import '../../models/game_group.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/feed_view_provider.dart';
import '../../providers/game_details_provider.dart';
import '../../providers/get_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/thread_provider.dart';
import '../../services/archive_cards.dart';
import '../../services/thread_parser.dart';
import '../../services/link_details.dart';
import '../../providers/feed_provider.dart' show siteSearchProvider;
import '../../providers/shell_provider.dart';
import '../../services/redirect_guard.dart' show siteOf;
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../common/art.dart';
import '../common/kit.dart';
import '../game/game_actions.dart';

/// Getting a game: pick a site, a platform and a host, then the site's real
/// page opens in the panel. It stays exactly as it is on the site, with any
/// check, wait or ad, and whoever is at the keyboard finishes it there. The app
/// only notices the download starting and takes it from there.
Future<void> showGetSheet(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  RawFeedItem? item,
  GameGroup? group,
  String version = '',
  ThreadSource? thread,
}) async {
  final notify = ref.read(notificationProvider.notifier);
  if (!await _readyToDownload(ref) || !context.mounted) return;

  final sources = [
    ?thread,
    for (final s in threadSources(item, group, ref)) if (thread == null || s.source != thread.source) s,
  ];
  if (sources.isEmpty) {
    notify.info('No site is linked to this game yet. Fetch its metadata first.');
    return;
  }

  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x80040509),
    transitionDuration: AppMotion.of(context, const Duration(milliseconds: 220)),
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerRight,
      child: _GetSheet(title: title, item: item, group: group, version: version, sources: sources),
    ),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0.06, 0), end: Offset.zero)
          .animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
      child: FadeTransition(opacity: animation, child: child),
    ),
  );
  ref.read(downloadsProvider.notifier).panelClosed();
}

/// Whether a download can start. Says why not.
Future<bool> _readyToDownload(WidgetRef ref) async {
  final why = await whyNoDownload(ref.read);
  if (why != null) ref.read(notificationProvider.notifier).info(why);
  return why == null;
}

/// The threads for a game, as [threadSourcesFrom] finds them.
List<ThreadSource> threadSources(RawFeedItem? item, GameGroup? group, WidgetRef ref) =>
    threadSourcesFrom(item, group, ref.read);

class _GetSheet extends ConsumerStatefulWidget {
  final String title;
  final RawFeedItem? item;
  final GameGroup? group;
  final String version;
  final List<ThreadSource> sources;

  const _GetSheet({
    required this.title,
    required this.item,
    required this.group,
    required this.version,
    required this.sources,
  });

  @override
  ConsumerState<_GetSheet> createState() => _GetSheetState();
}

class _GetSheetState extends ConsumerState<_GetSheet> {
  late final Map<String, String> _versions = siteVersions(widget.sources, ref.read);
  late ThreadSource _source = bestSource(widget.sources, _versions);
  String? _platform;
  bool _inSite = false;
  OldVersion _old = OldVersion.keep;

  /// The download is a different chapter from the installed version (#28).
  bool _otherChapter = false;
  int _jobsAtStart = 0;

  @override
  void initState() {
    super.initState();
    _otherChapter = isOtherChapter(widget.version, widget.group?.latestVersion);
    if (!_otherChapter && !ref.read(settingsProvider).keepOldVersion) _old = OldVersion.remove;
    _jobsAtStart = ref.read(downloadsProvider).length;
  }

  /// [isGame] is false for extras like a walkthrough, which aren't the game.
  void _openSite(String url, {bool isGame = true}) {
    final settings = ref.read(settingsProvider);
    final downloads = ref.read(downloadsProvider.notifier);
    downloads.intent = getIntent(
      title: widget.title,
      version: widget.version,
      source: _source,
      versions: _versions,
      old: _old,
      item: widget.item,
      group: widget.group,
      thread: ref.read(threadProvider(_source.url)).valueOrNull,
      isGame: isGame,
    );
    downloads.browserPanelOpen = true;
    final keep = _old == OldVersion.keep;
    if (!_otherChapter && settings.keepOldVersion != keep) ref.read(settingsProvider.notifier).setKeepOldVersion(keep);
    ref.read(siteBrowserProvider).open(url, downloadFolder: settings.libraryDir);
    setState(() => _inSite = true);
  }

  @override
  Widget build(BuildContext context) {
    // The moment a download starts, the sheet has done its job.
    ref.listen(downloadsProvider, (_, jobs) {
      if (jobs.length > _jobsAtStart && Navigator.of(context).canPop()) Navigator.of(context).pop();
    });

    final width = MediaQuery.sizeOf(context).width;
    return Material(
      color: AppColors.bgCard,
      child: AnimatedContainer(
        duration: AppMotion.of(context, const Duration(milliseconds: 250)),
        curve: Curves.easeOut,
        width: (_inSite ? 980.0 : 440.0).clamp(0.0, width),
        height: double.infinity,
        decoration: BoxDecoration(border: Border(left: BorderSide(color: AppColors.border))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Head(title: widget.title, version: widget.version, cover: widget.item?.coverUrl, source: _source),
            Expanded(child: _inSite ? const _SitePanel() : _choices()),
          ],
        ),
      ),
    );
  }

  Widget? _behindNote() {
    final note = behindNote(_source, widget.sources, _versions);
    if (note == null) return null;
    final (:text, :warn) = note;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(warn ? Icons.info_outline : Icons.check_circle_outline, size: 15, color: warn ? AppColors.warning : AppColors.textMuted),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: AppText.meta(color: warn ? AppColors.textPrimary : AppColors.textMuted))),
        ],
      ),
    );
  }

  Widget _choices() {
    final thread = ref.watch(threadProvider(_source.url));
    final installed = widget.group?.latestVersion;

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(text, style: AppText.body(fontWeight: FontWeight.w600)),
        );

    final sections = <Widget>[
      if (widget.sources.length > 1) ...[
        heading('Site'),
        _Picker<ThreadSource>(
          value: _source,
          options: [
            for (final s in widget.sources)
              (s, siteChoice(s, _versions)),
          ],
          onChanged: (s) => setState(() {
            _source = s;
            _platform = null;
          }),
        ),
        ?_behindNote(),
        const SizedBox(height: 18),
      ],
      ...thread.when(
        loading: () => [
          heading('Download'),
          Text('Reading the thread', style: AppText.body(color: AppColors.textMuted)),
        ],
        error: (_, _) => _noLinks(heading),
        data: (found) {
          final links = found?.downloads.links ?? const <ThreadLink>[];
          if (links.isEmpty) return _noLinks(heading);
          final platforms = found!.downloads.platforms;
          final platform = platforms.contains(_platform) ? _platform! : platforms.first;
          final hosts = links.where((l) => l.platform == platform).toList();
          return [
            if (platforms.length > 1) ...[
              heading('Platform'),
              _Picker<String>(
                value: platform,
                options: [for (final p in platforms) (p, p.isEmpty ? 'Other' : p)],
                onChanged: (p) => setState(() => _platform = p),
              ),
              const SizedBox(height: 18),
            ],
            if (hosts.length == 1 && hosts.single.host == 'Download page') ...[
              heading('Download'),
              Text('${siteName(_source.source)} keeps its links on one page.',
                  style: AppText.meta(color: AppColors.textMuted)),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: VpButton(
                  label: 'Open the download page',
                  tone: VpTone.primary,
                  onTap: () => _openSite(hosts.single.url),
                ),
              ),
            ] else ...[
              heading('Download from'),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 4.4,
                children: [
                  for (final link in hosts)
                    _Host(label: link.host, onTap: () => _openSite(link.url, isGame: link.platform != 'Extras')),
                ],
              ),
            ],
          ];
        },
      ),
      if (installed != null) ...[
        const SizedBox(height: 18),
        heading('After it installs'),
        if (_otherChapter)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(otherChapterNote(installed), style: AppText.meta(color: AppColors.warning)),
          ),
        for (final (choice, label) in oldVersionChoices(widget.group!, installed))
          _Radio(label: label, on: _old == choice, onTap: () => setState(() => _old = choice)),
        const SizedBox(height: 4),
        Text(oldVersionHelp, style: AppText.meta(color: AppColors.textMuted)),
      ],
      const SizedBox(height: 18),
      Text(getFooter, style: AppText.meta(color: AppColors.textMuted)),
    ];

    return ListView(padding: const EdgeInsets.all(16), children: sections);
  }

  List<Widget> _noLinks(Widget Function(String) heading) => [
        heading('Download'),
        Text(noLinksNote, style: AppText.meta(color: AppColors.textMuted)),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: VpButton(label: 'Open the thread', tone: VpTone.primary, onTap: () => _openSite(_source.url)),
        ),
      ];
}

class _Head extends StatelessWidget {
  final String title;
  final String version;
  final String? cover;
  final ThreadSource source;
  const _Head({required this.title, required this.version, required this.cover, required this.source});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            height: 36,
            child: ClipRRect(borderRadius: AppRadius.borderXs, child: GameArt(source: cover, decodeWidth: 96)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$title ${version.isEmpty ? '' : fmtVersion(version)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.display(fontSize: 18, height: 1.15, color: AppColors.textPrimary)),
                Text(siteName(source.source), style: AppText.meta(color: AppColors.textMuted)),
              ],
            ),
          ),
          VpIconButton(icon: Icons.close, tooltip: 'Close', onTap: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }
}

class _Picker<T> extends StatelessWidget {
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  const _Picker({required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: AppRadius.borderMd),
        child: ClipRRect(
          borderRadius: AppRadius.borderMd,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (v, label) in options)
                Pressable(
                  onTap: () => onChanged(v),
                  selected: v == value,
                  label: label,
                  radius: BorderRadius.zero,
                  builder: (context, states) => Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    color: v == value ? AppColors.bgActive : Colors.transparent,
                    child: Text(label,
                        style: AppText.body(
                          fontWeight: FontWeight.w500,
                          color: v == value ? AppColors.textPrimary : AppColors.textSecondary,
                        )),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Host extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _Host({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      label: 'Download from $label',
      builder: (context, states) => Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.bgHover,
          border: Border.all(color: states.contains(WidgetState.hovered) ? AppColors.accent : AppColors.border),
          borderRadius: AppRadius.borderMd,
        ),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.ui(fontSize: 13, height: 1, fontWeight: FontWeight.w600, letterSpacing: 0.3, color: AppColors.textPrimary)),
      ),
    );
  }
}

class _Radio extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback onTap;
  const _Radio({required this.label, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      label: label,
      selected: on,
      builder: (context, states) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Icon(on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                size: 16, color: on ? AppColors.accent : AppColors.textMuted),
            const SizedBox(width: 9),
            Text(label, style: AppText.body(color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}

/// The in-app browser: a plain address line and the site's page.
class _SitePanel extends ConsumerWidget {
  const _SitePanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final browser = ref.watch(siteBrowserProvider);
    final controller = browser.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Row(
            children: [
              VpIconButton(icon: Icons.arrow_back, tooltip: 'Back', onTap: browser.canGoBack ? browser.back : null),
              VpIconButton(icon: Icons.arrow_forward, tooltip: 'Forward', onTap: browser.canGoForward ? browser.forward : null),
              VpIconButton(icon: Icons.refresh, tooltip: 'Reload', onTap: browser.reload),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: AppColors.bgSecondary,
                    border: Border.all(color: AppColors.border),
                    borderRadius: AppRadius.borderMd,
                  ),
                  child: Row(
                    children: [
                      Icon(browser.url.startsWith('https') ? Icons.lock_outline : Icons.public,
                          size: 14, color: browser.url.startsWith('https') ? AppColors.accent : AppColors.textMuted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(browser.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.ui(fontSize: 12.5, height: 1, color: AppColors.textSecondary)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (browser.blocked != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              decoration: BoxDecoration(
                color: AppColors.bgSecondary,
                border: Border.all(color: AppColors.border),
                borderRadius: AppRadius.borderMd,
              ),
              child: Row(
                children: [
                  Icon(Icons.block, size: 14, color: AppColors.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Stopped the page from sending you to ${siteOf(browser.blocked!)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.ui(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                  ),
                  VpButton(label: 'Go there anyway', small: true, tone: VpTone.quiet, onTap: browser.goAnyway),
                  VpIconButton(icon: Icons.close, tooltip: 'Dismiss', onTap: browser.dismissBlocked),
                ],
              ),
            ),
          ),
        const SizedBox(height: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              child: browser.error != null
                  ? Center(child: Text(browser.error!, style: AppText.body(color: AppColors.textSecondary)))
                  : controller == null || !controller.value.isInitialized
                      ? Center(child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent))
                      : Webview(controller),
            ),
          ),
        ),
      ],
    );
  }
}


// ═══════════════════════════════════════════════════════════════════
// ADD LINK (#50)
// ═══════════════════════════════════════════════════════════════════

/// Archive's **Add link**: paste a download or mirror link, a host page or a
/// game's page. A thread on a site the app reads goes to the Get sheet.
/// Anything else is read for what it says about the game, shown with where
/// each value came from to tick what to keep, and then opens in the in-app
/// browser, where the download is started by whoever is at the keyboard, as
/// in the Get sheet. The file lands in the library and extracts by itself;
/// the ticked details go with it.
Future<void> showAddLinkSheet(BuildContext context, WidgetRef ref) async {
  if (!await _readyToDownload(ref) || !context.mounted) return;
  final thread = await showGeneralDialog<PastedLink>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x80040509),
    transitionDuration: AppMotion.of(context, const Duration(milliseconds: 220)),
    pageBuilder: (context, _, _) => const Align(alignment: Alignment.centerRight, child: _LinkSheet()),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0.06, 0), end: Offset.zero)
          .animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
      child: FadeTransition(opacity: animation, child: child),
    ),
  );
  ref.read(downloadsProvider.notifier).panelClosed();
  // A forum thread: the Get sheet knows its links and details.
  if (thread != null && context.mounted) {
    await showGetSheet(context, ref,
        title: titleFromThreadUrl(thread.url), thread: (source: thread.source, url: thread.url));
  }
}

/// Reads a page for [detailsFromPage]. Null when it can't be read; a page
/// that needs a browser (most file hosts build theirs in script) gives little
/// and that's fine: the file name comes when the download starts.
Future<String?> _readPage(String url) async {
  const limit = 3000000;
  final client = http.Client();
  try {
    final req = http.Request('GET', Uri.parse(url))
      ..headers.addAll({
        'User-Agent': 'VN-Pathfinder/2.0 (https://github.com/NikoCloud/vn-pathfinder-flutter)',
        'Accept': 'text/html,application/xhtml+xml',
      });
    final resp = await client.send(req).timeout(const Duration(seconds: 15));
    final type = resp.headers['content-type'] ?? '';
    if (resp.statusCode != 200 || !type.contains('html')) return null;
    // Only the first 3 MB: a link can point at a huge file that only claims
    // to be a page, and reading it whole would fill the memory.
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in resp.stream.timeout(const Duration(seconds: 15))) {
      bytes.add(chunk);
      if (bytes.length >= limit) break;
    }
    final body = utf8.decode(bytes.takeBytes(), allowMalformed: true);
    return body.length > limit ? body.substring(0, limit) : body;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

class _LinkSheet extends ConsumerStatefulWidget {
  const _LinkSheet();

  @override
  ConsumerState<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends ConsumerState<_LinkSheet> {
  final _field = TextEditingController();
  PastedLink? _link;
  bool _reading = false;
  String? _error;
  Map<FoundField, List<Found>> _choices = const {};

  /// The value picked for each field; a field missing here isn't used.
  final _picked = <FoundField, Found>{};
  bool _inSite = false;
  int _jobsAtStart = 0;

  @override
  void initState() {
    super.initState();
    _jobsAtStart = ref.read(downloadsProvider).length;
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final link = readPastedLink(_field.text);
    if (link == null) {
      setState(() => _error = "That isn't a web address.");
      return;
    }
    if (link.kind == LinkKind.thread) {
      Navigator.of(context).pop(link);
      return;
    }
    setState(() {
      _link = link;
      _reading = true;
      _error = null;
    });
    final found = <Found>[];
    if (link.kind != LinkKind.file) {
      final html = await _readPage(link.url);
      if (html != null) found.addAll(detailsFromPage(html, link.url));
    } else {
      found.addAll(detailsFromFileName(Uri.decodeComponent(Uri.parse(link.url).pathSegments.last)));
    }
    if (!mounted) return;
    final choices = choicesOf(found);
    setState(() {
      _reading = false;
      _choices = choices;
      _picked
        ..clear()
        ..addAll({for (final e in choices.entries) e.key: e.value.first});
    });
  }

  String get _title => _picked[FoundField.title]?.value ?? '';

  void _download() {
    final link = _link!;
    final settings = ref.read(settingsProvider);
    final downloads = ref.read(downloadsProvider.notifier);
    String pick(FoundField f) => _picked[f]?.value ?? '';
    final title = pick(FoundField.title);
    final meta = <String, dynamic>{
      if (title.isNotEmpty) 'title': title,
      if (pick(FoundField.developer).isNotEmpty) 'developer': pick(FoundField.developer),
      if (pick(FoundField.synopsis).isNotEmpty) 'synopsis': pick(FoundField.synopsis),
      'source_url': link.url,
    };
    downloads.intent = DownloadIntent(
      title: title.isNotEmpty ? title : siteOf(link.url),
      cover: pick(FoundField.cover),
      version: pick(FoundField.version),
      // Without a title the card has nothing to name the folder by; the
      // archive's own name does it then.
      card: title.isEmpty
          ? null
          : ArchiveCardDraft(metadata: meta, version: pick(FoundField.version), coverUrl: pick(FoundField.cover)),
    );
    downloads.browserPanelOpen = true;
    ref.read(siteBrowserProvider).open(link.url, downloadFolder: settings.libraryDir);
    setState(() => _inSite = true);
  }

  /// Looks the title up on the sites, as the Feed's Search online sources does.
  void _searchSites() {
    final title = _title;
    ref.read(feedFilterProvider.notifier).update((f) => f.copyWith(query: title, shelf: FeedShelf.all));
    ref.read(siteSearchProvider.notifier).search(title, ref.read(siteSearchSitesProvider));
    ref.read(activeTabProvider.notifier).state = AppTab.feed;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(downloadsProvider, (_, jobs) {
      if (jobs.length > _jobsAtStart && Navigator.of(context).canPop()) Navigator.of(context).pop();
    });
    final width = MediaQuery.sizeOf(context).width;
    return Material(
      color: AppColors.bgCard,
      child: AnimatedContainer(
        duration: AppMotion.of(context, const Duration(milliseconds: 250)),
        curve: Curves.easeOut,
        width: (_inSite ? 980.0 : 480.0).clamp(0.0, width),
        height: double.infinity,
        decoration: BoxDecoration(border: Border(left: BorderSide(color: AppColors.border))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
              child: Row(children: [
                Expanded(child: Text('Add link', style: AppText.display(fontSize: 18, height: 1.15, color: AppColors.textPrimary))),
                VpIconButton(icon: Icons.close, tooltip: 'Close', onTap: () => Navigator.of(context).pop()),
              ]),
            ),
            Expanded(child: _inSite ? const _SitePanel() : _form()),
          ],
        ),
      ),
    );
  }

  Widget _form() {
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(text, style: AppText.body(fontWeight: FontWeight.w600)),
        );
    const names = {
      FoundField.title: 'Title',
      FoundField.version: 'Version',
      FoundField.developer: 'Developer',
      FoundField.cover: 'Cover',
      FoundField.synopsis: 'Description',
    };
    final link = _link;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Paste a download or mirror link, a file host page, or a game\'s page. A thread on F95Zone, LewdCorner or '
            "Azkosel's Corner opens the usual Get sheet.",
            style: AppText.meta(color: AppColors.textMuted)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: VpField(
              hint: 'https://…',
              icon: Icons.link,
              controller: _field,
              autofocus: true,
              onSubmitted: (_) => _read(),
            ),
          ),
          const SizedBox(width: 8),
          VpButton(label: 'Read link', small: true, tone: link == null ? VpTone.primary : VpTone.quiet, onTap: _reading ? null : _read),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: AppText.meta(color: AppColors.danger)),
        ],
        if (_reading) ...[
          const SizedBox(height: 18),
          Text('Reading the page', style: AppText.body(color: AppColors.textMuted)),
        ],
        if (link != null && !_reading) ...[
          const SizedBox(height: 18),
          Text(
            switch (link.kind) {
              LinkKind.host => 'A file host. The file\'s name will also name the game when it arrives.',
              LinkKind.file => 'A file. It downloads as soon as it opens.',
              _ => 'A page the app doesn\'t know. Below is what it says about the game.',
            },
            style: AppText.meta(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          if (_choices.isEmpty)
            Text('The page gave nothing about the game. The archive\'s name will be used, and Fetch Metadata can fill in the rest once it\'s in your library.',
                style: AppText.body(color: AppColors.textSecondary)),
          for (final field in FoundField.values)
            if (_choices[field] case final options?) ...[
              Row(children: [
                Expanded(child: heading(names[field]!)),
                Text('Use', style: AppText.meta(color: AppColors.textMuted)),
                Checkbox(
                  value: _picked.containsKey(field),
                  onChanged: (v) => setState(() => v == true ? _picked[field] = options.first : _picked.remove(field)),
                ),
              ]),
              for (final o in options.take(4))
                _Radio(
                  label: field == FoundField.cover
                      ? 'Image (${o.from.label})'
                      : '${o.value.length > 90 ? '${o.value.substring(0, 90)}…' : o.value}  ·  ${o.from.label}',
                  on: _picked[field] == o,
                  onTap: () => setState(() => _picked[field] = o),
                ),
              if (field == FoundField.cover && _picked[field] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SizedBox(
                    height: 90,
                    child: ClipRRect(borderRadius: AppRadius.borderXs, child: GameArt(source: _picked[field]!.value, decodeWidth: 240)),
                  ),
                ),
              const SizedBox(height: 10),
            ],
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            VpButton(label: 'Download', icon: Icons.download, tone: VpTone.primary, onTap: _download),
            if (_title.isNotEmpty) VpButton(label: 'Search the sites for "$_title"', icon: Icons.search, tone: VpTone.quiet, onTap: _searchSites),
          ]),
          const SizedBox(height: 14),
          Text(
            'The page opens here; start the download on it as usual. The file goes to your library folder and extracts by '
            'itself, with the details you ticked. Fetch Metadata on the game page can find more once it\'s in.',
            style: AppText.meta(color: AppColors.textMuted),
          ),
        ],
      ],
    );
  }
}
