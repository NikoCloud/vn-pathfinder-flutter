import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../theme.dart';
import '../../models/game_group.dart';
import '../../providers/library_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/fetch_merge.dart';
import '../../services/metadata_service.dart';
import '../../services/scraping_service.dart' show ScrapingException, ScrapingService, scrapingServiceProvider, scrapingSessionProvider;
import '../../services/scanner_service.dart';
import '../../utils/formatters.dart';
import 'local_fetch_panel.dart';
import '../../providers/update_provider.dart';
import '../../services/folder_reach.dart';

// ── Entry point ───────────────────────────────────────────────────────────────

Future<void> showMetadataFetchModal(BuildContext context, GameGroup group) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.7),
    builder: (_) => MetadataFetchModal(group: group),
  );
}

// ── Provider enum ─────────────────────────────────────────────────────────────

enum _Provider { vndb, f95zone, lewdcorner, azc, itchio }

extension _ProviderX on _Provider {
  String get label => switch (this) {
        _Provider.vndb       => 'VNDB',
        _Provider.f95zone    => 'F95Zone',
        _Provider.lewdcorner => 'LewdCorner',
        _Provider.azc        => "Azkosel's",
        _Provider.itchio     => 'itch.io',
      };

  // Short label used in mixer pills
  String get shortLabel => switch (this) {
        _Provider.vndb       => 'VNDB',
        _Provider.f95zone    => 'F95',
        _Provider.lewdcorner => 'LC',
        _Provider.azc        => 'AzC',
        _Provider.itchio     => 'itch',
      };

  // Key in AppSettings.siteCredentials (empty = no login needed)
  String get credKey => switch (this) {
        _Provider.vndb       => '',
        _Provider.f95zone    => 'f95zone',
        _Provider.lewdcorner => 'lewdcorner',
        _Provider.azc        => 'azc',
        _Provider.itchio     => 'itchio',
      };

  // Matches MetadataResult.provider string (used for enrichment check)
  // ignore: unused_element
  String get resultKey => switch (this) {
        _Provider.vndb       => 'vndb',
        _Provider.f95zone    => 'f95zone',
        _Provider.lewdcorner => 'lewdcorner',
        _Provider.azc        => 'azc',
        _Provider.itchio     => 'itchio',
      };

  // Only VNDB has a public API — everything else needs a browser session.
  bool get requiresAuth => this != _Provider.vndb;
}

// ── Field keys ────────────────────────────────────────────────────────────────

/// Fields that come from one source. Tags and creator links combine sources
/// instead (#43).
const _kFields = ['title', 'developer', 'synopsis', 'images'];

/// Source order for the name, developer, synopsis, tags and links: the
/// curated database first (GameStoryLog would join it, #42), then the forums.
const _curatedFirst = [_Provider.vndb, _Provider.f95zone, _Provider.lewdcorner, _Provider.azc, _Provider.itchio];

/// Source order for the release date: a thread is updated the day a build is
/// out, a curated entry can lag.
const _forumsFirst = [_Provider.f95zone, _Provider.lewdcorner, _Provider.azc, _Provider.vndb, _Provider.itchio];

// ── Root widget ───────────────────────────────────────────────────────────────

class MetadataFetchModal extends ConsumerStatefulWidget {
  final GameGroup group;
  const MetadataFetchModal({super.key, required this.group});

  @override
  ConsumerState<MetadataFetchModal> createState() => _MetadataFetchModalState();
}

class _MetadataFetchModalState extends ConsumerState<MetadataFetchModal> {
  late final TextEditingController _queryCtrl;
  _Provider _activeTab = _Provider.vndb;

  /// The Local source (#25): the game's own files. Shown first in Lockdown,
  /// or with Metadata Scraping off, where it's the only one that works.
  late bool _local;

  // ── Per-provider parallel search state ────────────────────────────────────
  final Map<_Provider, List<MetadataResult>> _resultsByProvider = {};
  final Map<_Provider, bool> _loadingByProvider = {};
  final Map<_Provider, String?> _errorByProvider = {};

  // ── Per-provider picked result + enrichment state ─────────────────────────
  // One result picked per provider simultaneously — not a single global pick.
  final Map<_Provider, MetadataResult?> _pickedByProvider = {};
  final Map<_Provider, bool> _enrichingByProvider = {};

  // ── Field mixer: which provider supplies each field ───────────────────────
  final Map<String, _Provider?> _fieldSource = {
    for (final f in _kFields) f: null,
  };

  /// Fields the user chose a source for; automatic picks leave them alone.
  final Set<String> _manualFields = {};

  /// The user's ticks on tag sources and creator links, over the defaults.
  final Map<_Provider, bool> _tagChoice = {};
  final Map<String, bool> _linkChoice = {};

  // Which image is the cover and which are left out, for the images source.
  String? _coverPick;
  final Set<String> _removedImages = {};

  // ── Convenience getters for the active tab ────────────────────────────────
  List<MetadataResult> get _tabResults => _resultsByProvider[_activeTab] ?? [];
  bool get _tabLoading => _loadingByProvider[_activeTab] ?? false;
  String? get _tabError => _errorByProvider[_activeTab];
  bool get _anyLoading => _loadingByProvider.values.any((v) => v);
  bool get _anyPicked => _pickedByProvider.values.any((r) => r != null);

  // ── Apply state ───────────────────────────────────────────────────────────
  bool _applying = false;
  String? _applyError;
  bool _downloadImages = true;
  int _dlDone = 0;
  int _dlTotal = 0;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  // Read once in initState: Riverpod forbids using `ref` in dispose(), and
  // doing so threw before the session was released — leaving the WebView
  // running after the modal closed.
  late final ScrapingService _scraping;
  late final StateController<int> _sessions;
  bool _sessionAcquired = false;

  // Previews of login-only images with no public thumbnail, fetched once each
  // through the logged-in WebView.
  final Map<String, Future<Uint8List?>> _loginImages = {};
  Future<Uint8List?> _loginImageBytes(String url) => _loginImages.putIfAbsent(
      url, () => MetadataService.fetchImageBytes(url, _scraping));

  @override
  void initState() {
    super.initState();
    _queryCtrl = TextEditingController(text: widget.group.effectiveTitle);
    final s = ref.read(settingsProvider);
    _local = s.lockdown || !s.fetchMetadata;
    _scraping = ref.read(scrapingServiceProvider);
    _sessions = ref.read(scrapingSessionProvider.notifier);
    // Acquire a scraping session — this brings the WebView2 instance online.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sessions.update((s) => s + 1);
      _sessionAcquired = true;
      _search();
    });
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    // Cancel pending requests immediately and release the scraping session.
    // ScrapingWebView disposes the WebView when the count drops to zero.
    _scraping.cancelPending();
    if (_sessionAcquired) {
      // Deferred so the provider doesn't change while the tree is unmounting.
      final sessions = _sessions;
      Future.microtask(() => sessions.update((s) => (s - 1).clamp(0, 999)));
    }
    super.dispose();
  }

  // ── Search ────────────────────────────────────────────────────────────────

  Future<void> _search() async {
    final query = _queryCtrl.text.trim();
    if (query.isEmpty) return;

    final settings = ref.read(settingsProvider);
    if (settings.lockdown || !settings.fetchMetadata) {
      setState(() {
        for (final p in _Provider.values) {
          _errorByProvider[p] = settings.lockdown
              ? 'Network locked down. Enable it in Settings → Network.'
              : 'Metadata Scraping is off. Enable it in Settings → Network.';
          _loadingByProvider[p] = false;
        }
      });
      return;
    }

    final gen = ++_searchGen;
    _probedItchTargets.clear();
    setState(() {
      for (final p in _Provider.values) {
        _loadingByProvider[p] = true;
        _errorByProvider[p] = null;
        _resultsByProvider[p] = [];
        _pickedByProvider[p] = null;
        _enrichingByProvider[p] = false;
      }
      for (final f in _kFields) {
        _fieldSource[f] = null;
      }
      _manualFields.clear();
      _tagChoice.clear();
      _linkChoice.clear();
      _applyError = null;
    });

    final scraping = ref.read(scrapingServiceProvider);
    // All four fire in parallel; ScrapingService queues WebView requests internally.
    await Future.wait(_Provider.values.map((p) => _searchOne(p, query, scraping, gen: gen)));
  }

  /// Incremented on every new search so in-flight enrichments or creator
  /// reconciliations from a previous search never write into the new one.
  int _searchGen = 0;

  /// Creator/direct itch.io URLs already probed during the current [_searchGen]
  /// so multiple providers reporting the same developer don't re-hit itch.io.
  final Set<String> _probedItchTargets = {};

  String _knownDeveloper() {
    for (final p in const [
      _Provider.f95zone,
      _Provider.lewdcorner,
      _Provider.azc,
      _Provider.vndb,
    ]) {
      final dev = _pickedByProvider[p]?.developer.trim() ?? '';
      if (dev.isNotEmpty) return dev;
    }
    return widget.group.effectiveDeveloper.trim();
  }

  List<String> _knownItchHintUrls() => [
        for (final p in const [
          _Provider.f95zone,
          _Provider.lewdcorner,
          _Provider.azc,
          _Provider.vndb,
        ])
          ...?_pickedByProvider[p]?.supportLinks,
        ...widget.group.newestMetaSupportLinks,
      ];

  Future<void> _searchOne(
      _Provider prov, String query, ScrapingService scraping,
      {required int gen}) async {
    try {
      // The forums need the login cookies, so they're skipped with logins off.
      final needsLogin = prov == _Provider.f95zone || prov == _Provider.lewdcorner || prov == _Provider.azc;
      if (needsLogin && !ref.read(settingsProvider).allowProviderLogin) {
        throw const ScrapingException('Site Logins are off. Enable them in Settings → Network.');
      }

      final results = await MetadataService.retryOnce(() async => switch (prov) {
        _Provider.vndb       => await MetadataService.searchVndb(query),
        _Provider.f95zone    => await MetadataService.searchF95Zone(query, scraping),
        _Provider.lewdcorner => await MetadataService.searchLewdCorner(query, scraping),
        _Provider.azc        => await MetadataService.searchAzkosel(query, scraping),
        _Provider.itchio     => await MetadataService.searchItchio(
            query,
            scraping,
            developer: _knownDeveloper(),
            hintUrls: _knownItchHintUrls(),
            alreadyProbed: _probedItchTargets,
          ),
      });

      if (!mounted || gen != _searchGen) return;
      setState(() {
        _resultsByProvider[prov] = results;
        _loadingByProvider[prov] = false;
        if (results.isEmpty) _errorByProvider[prov] = 'No results found.';
      });

      // Auto-pick first result for every provider, not just the active tab.
      // For itch.io, only auto-pick when the top result actually matches the
      // game so unrelated jam results don't pollute itch_url or developer.
      if (results.isNotEmpty && _pickedByProvider[prov] == null) {
        final shouldPick = prov != _Provider.itchio ||
            MetadataService.isRelevantItchMatch(
              results.first,
              query: query,
              developer: _knownDeveloper(),
              hintUrls: _knownItchHintUrls(),
            );
        if (shouldPick) {
          await _pickResult(prov, results.first, autoAssign: true, gen: gen);
        }
      }
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _loadingByProvider[prov] = false;
        _errorByProvider[prov] = e is ScrapingException ? e.message : 'Search failed: $e';
      });
    }
  }

  // ── Pick & enrich ─────────────────────────────────────────────────────────

  Future<void> _pickResult(_Provider prov, MetadataResult r,
      {bool autoAssign = false, int? gen}) async {
    final activeGen = gen ?? _searchGen;
    if (!mounted || activeGen != _searchGen) return;
    setState(() {
      _pickedByProvider[prov] = r;
      if (autoAssign) _autoAssignFields(prov, r);
    });

    if (prov != _Provider.itchio && (r.developer.isNotEmpty || r.supportLinks.isNotEmpty)) {
      unawaited(_reconcileItchWithKnownCreator(_queryCtrl.text.trim(), _scraping, gen: activeGen));
    }

    // Enrich XenForo results (F95/LC/AzC) or itch.io game pages for full images/synopsis/tags
    if (r.provider == 'f95zone' ||
        r.provider == 'lewdcorner' ||
        r.provider == 'azc' ||
        r.provider == 'itchio') {
      if (!mounted || activeGen != _searchGen) return;
      setState(() => _enrichingByProvider[prov] = true);
      final scraping = ref.read(scrapingServiceProvider);
      try {
        final enriched = r.provider == 'itchio'
            ? await MetadataService.fetchItchDetails(r, scraping)
            : await MetadataService.fetchThreadDetails(r, scraping);
        if (!mounted || activeGen != _searchGen) return;
        if (_pickedByProvider[prov] == r) {
          setState(() {
            _pickedByProvider[prov] = enriched;
            _enrichingByProvider[prov] = false;
            if (autoAssign) _autoAssignFields(prov, enriched);
          });
          if (enriched.imagesLocked) {
            ref.read(notificationProvider.notifier).warning(
                'This thread hides its images from your account. '
                'Log in, or check you have the forum role it needs.');
          }
          if (prov != _Provider.itchio &&
              (enriched.developer.isNotEmpty || enriched.supportLinks.isNotEmpty)) {
            unawaited(_reconcileItchWithKnownCreator(_queryCtrl.text.trim(), scraping, gen: activeGen));
          }
        }
      } catch (_) {
        if (mounted && activeGen == _searchGen) {
          setState(() => _enrichingByProvider[prov] = false);
        }
      }
    }
  }

  /// When VNDB or a forum thread reveals the game's developer or creator
  /// `*.itch.io` link after `searchItchio` has already started/finished:
  /// 1. Drops any auto-picked itch.io jam game whose author conflicts with the
  ///    real developer.
  /// 2. Queries the creator's itch.io profile so de-indexed NSFW games appear
  ///    at the top of the itch.io tab and get auto-picked.
  Future<void> _reconcileItchWithKnownCreator(
    String query,
    ScrapingService scraping, {
    required int gen,
  }) async {
    if (!mounted || gen != _searchGen || query.isEmpty) return;
    final dev = _knownDeveloper();
    final hints = _knownItchHintUrls();
    if (dev.isEmpty && hints.isEmpty) return;

    final currentItch = _pickedByProvider[_Provider.itchio];
    if (currentItch != null &&
        !MetadataService.isRelevantItchMatch(
          currentItch,
          query: query,
          developer: dev,
          hintUrls: hints,
        )) {
      setState(() {
        _pickedByProvider[_Provider.itchio] = null;
        for (final field in _kFields) {
          if (_fieldSource[field] == _Provider.itchio) {
            _fieldSource[field] = null;
          }
        }
        for (final p in const [
          _Provider.f95zone,
          _Provider.lewdcorner,
          _Provider.azc,
          _Provider.vndb,
        ]) {
          final picked = _pickedByProvider[p];
          if (picked != null) _autoAssignFields(p, picked);
        }
      });
    }

    final existing = _resultsByProvider[_Provider.itchio] ?? const [];
    final hasVerified = existing.any((c) => MetadataService.isRelevantItchMatch(
          c,
          query: query,
          developer: dev,
          hintUrls: hints,
        ));

    var combined = MetadataService.rankItchResults(
      existing,
      query: query,
      developer: dev,
      hintUrls: hints,
    );

    if (!hasVerified) {
      final fromCreator = await MetadataService.discoverItchFromCreator(
        query,
        scraping,
        developer: dev,
        hintUrls: hints,
        alreadyProbed: _probedItchTargets,
      );
      if (!mounted || gen != _searchGen) return;
      if (fromCreator.isNotEmpty) {
        combined = MetadataService.rankItchResults(
          [...fromCreator, ...combined],
          query: query,
          developer: dev,
          hintUrls: hints,
        ).take(15).toList();
      }
    }

    if (!mounted || gen != _searchGen) return;
    setState(() {
      _resultsByProvider[_Provider.itchio] = combined;
      if (combined.isNotEmpty) _errorByProvider[_Provider.itchio] = null;
    });

    if (_pickedByProvider[_Provider.itchio] == null &&
        combined.isNotEmpty &&
        MetadataService.isRelevantItchMatch(
          combined.first,
          query: query,
          developer: dev,
          hintUrls: hints,
        )) {
      await _pickResult(_Provider.itchio, combined.first, autoAssign: true, gen: gen);
    }
  }

  // ── Same-game check and combined fields (#43) ───────────────────────────

  /// The picked result the others are checked against: the highest-priority
  /// one that is clearly this game (see [anchorResult]).
  MetadataResult? get _anchor => anchorResult(
        [for (final p in _curatedFirst) ?_pickedByProvider[p]],
        title: widget.group.effectiveTitle,
        query: _queryCtrl.text,
        developer: widget.group.effectiveDeveloper,
      );

  /// Whether [p]'s picked result is this game. Only these start ticked.
  bool _matches(_Provider p, [MetadataResult? anchor]) {
    final r = _pickedByProvider[p];
    return r != null && passesSameGame(r, anchor ?? _anchor);
  }

  bool _tagTicked(_Provider p, MetadataResult? anchor) =>
      (_pickedByProvider[p]?.tags.isNotEmpty ?? false) && (_tagChoice[p] ?? _matches(p, anchor));

  List<MergedTag> _mergedTags(MetadataResult? anchor) => mergeTags([
        for (final p in _curatedFirst)
          if (_tagTicked(p, anchor)) (p.label, _pickedByProvider[p]!.tags),
      ]);

  static List<FoundLink> _linksOf(MetadataResult r) => r.foundLinks.isNotEmpty
      ? r.foundLinks
      : [for (final u in r.supportLinks) (url: u, where: LinkWhere.creatorRecord)];

  /// Every creator link of every picked source, highest priority first.
  List<LinkRow> get _linkRows => [
        for (final p in _curatedFirst)
          if (_pickedByProvider[p] != null) ...linkRowsFor(p.label, _linksOf(_pickedByProvider[p]!)),
      ];

  bool _linkTicked(LinkRow row, MetadataResult? anchor) {
    final prov = _Provider.values.firstWhere((p) => p.label == row.source);
    return _linkChoice[row.id] ?? linkStartsTicked(row, sourceMatches: _matches(prov, anchor));
  }

  bool _hasDataFor(String field, MetadataResult r) => switch (field) {
        'title'     => r.title.isNotEmpty,
        'developer' => r.developer.isNotEmpty,
        'synopsis'  => r.synopsis.isNotEmpty,
        'tags'      => r.tags.isNotEmpty,
        'images'    => r.coverUrl.isNotEmpty || r.screenshotUrls.isNotEmpty,
        _           => false,
      };

  /// The source for a one-source field: the first of [order] with data that
  /// is this game, else the first with data at all (shown, so it can be
  /// changed).
  _Provider? _bestSource(String field, List<_Provider> order, MetadataResult? anchor) {
    _Provider? fallback;
    for (final p in order) {
      final r = _pickedByProvider[p];
      if (r == null || !_hasDataFor(field, r)) continue;
      if (_matches(p, anchor)) return p;
      fallback ??= p;
    }
    return fallback;
  }

  /// Chooses the source for each one-source field the user hasn't chosen:
  /// title, developer and synopsis by [_curatedFirst]; images as before, the
  /// first source with images, kept while it has them.
  void _autoAssignFields(_Provider prov, MetadataResult r) {
    final anchor = _anchor;
    for (final field in const ['title', 'developer', 'synopsis']) {
      if (_manualFields.contains(field)) continue;
      _fieldSource[field] = _bestSource(field, _curatedFirst, anchor);
    }
    if (!_manualFields.contains('images') && _hasDataFor('images', r)) {
      final current = _fieldSource['images'];
      if (current == null || !_providerHasDataFor('images', current)) _fieldSource['images'] = prov;
    }
  }

  bool _providerHasDataFor(String field, _Provider prov) {
    final r = _pickedByProvider[prov];
    return r != null && _hasDataFor(field, r);
  }

  // ── Apply ─────────────────────────────────────────────────────────────────

  Future<void> _apply() async {
    if (!_anyPicked) return;
    final v = widget.group.latestVersion;
    if (v == null) {
      setState(() => _applyError = 'No game version found — cannot save metadata.');
      return;
    }

    setState(() { _applying = true; _applyError = null; });

    // The game's folder may be on a network share that's off: ask in the
    // background with a time limit rather than freeze the window (#62).
    if (!await FolderReach.exists(v.folderPath.path)) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _applyError = "This game's folder isn't reachable right now (${FolderReach.rootOf(v.folderPath.path)}), so nothing was saved. "
            "Connect that drive or turn on the computer it's on, then try again.";
      });
      return;
    }

    try {
      final meta = Map<String, dynamic>.from(await _loadMetaInBackground(v.folderPath.path));

      // Reads the picked result for [field]'s chosen source, applies [write] if data exists.
      void applyField(String field, void Function(MetadataResult r) write) {
        final src = _fieldSource[field];
        if (src == null) return;
        final r = _pickedByProvider[src];
        if (r != null) write(r);
      }

      applyField('title',     (r) { if (r.title.isNotEmpty)     meta['title']        = r.title; });
      applyField('developer', (r) { if (r.developer.isNotEmpty) meta['developer']    = r.developer; });
      applyField('synopsis',  (r) { if (r.synopsis.isNotEmpty)  meta['synopsis']     = r.synopsis; });

      // Tags from every ticked source, one per key, with where each came
      // from so later features can weigh them (#43).
      final anchor = _anchor;
      final tags = _mergedTags(anchor);
      if (tags.isNotEmpty) {
        meta['tags_fetched'] = [for (final t in tags) t.tag];
        meta['tag_sources'] = {for (final t in tags) t.tag: t.sources};
      }

      // Release date: forums first, from this game.
      for (final p in [
        for (final p in _forumsFirst)
          if (_matches(p, anchor)) p,
        for (final p in _forumsFirst)
          if (!_matches(p, anchor)) p,
      ]) {
        final r = _pickedByProvider[p];
        if (r != null && r.releaseDate.isNotEmpty) {
          meta['release_date'] = r.releaseDate;
          break;
        }
      }

      // Rating — F95Zone's when it has one, it's the most used
      final rated = [
        _pickedByProvider[_Provider.f95zone],
        ..._pickedByProvider.values,
      ].whereType<MetadataResult>().where((r) => r.rating > 0);
      if (rated.isNotEmpty) meta['rating'] = rated.first.rating;

      // Creator links: only the ticked rows, one per platform; Discord only
      // from a ticked link (#43).
      final support = chosenLinks(_linkRows, (row) => _linkTicked(row, anchor));
      if (support.isNotEmpty) {
        meta['support_links'] = support.map((l) => l.url).toList();
        final discord = support.where((l) => l.label == 'Discord').firstOrNull;
        if (discord != null) meta['discord_url'] = discord.url;
      }

      // Other games by the developer, from sources that are this game.
      final devSrc = _fieldSource['developer'];
      final otherGames = otherGameLinksFrom(
        [
          if (devSrc != null && _matches(devSrc, anchor)) ...?_pickedByProvider[devSrc]?.otherGames,
          for (final p in _curatedFirst)
            if (_matches(p, anchor)) ...?_pickedByProvider[p]?.otherGames,
        ],
        excludeTitle: (meta['title'] as String?) ?? widget.group.effectiveTitle,
      );
      if (otherGames.isNotEmpty) {
        meta['other_games'] = [
          for (final g in otherGames) {'title': g.title, 'url': g.url},
        ];
      }

      // Source addresses: for sources that are this game, or that a field
      // uses. A different game's page is never saved as this one's.
      final used = {for (final p in _fieldSource.values) ?p};
      for (final entry in _pickedByProvider.entries) {
        final r = entry.value;
        if (r == null || r.sourceUrl.isEmpty) continue;
        if (!_matches(entry.key, anchor) && !used.contains(entry.key)) continue;
        switch (entry.key) {
          case _Provider.vndb:       meta['vndb_url'] = r.sourceUrl;
          case _Provider.f95zone:    meta['f95_url']  = r.sourceUrl;
          case _Provider.lewdcorner: meta['lc_url']   = r.sourceUrl;
          case _Provider.azc:        meta['azc_url']  = r.sourceUrl;
          case _Provider.itchio:     meta['itch_url'] = r.sourceUrl;
        }
      }

      // Primary source_url = image source provider, or first available
      final imgSrc = _fieldSource['images'];
      final primaryUrl = (imgSrc != null ? _pickedByProvider[imgSrc]?.sourceUrl : null) ??
          _pickedByProvider.values
              .firstWhere((r) => r != null, orElse: () => null)
              ?.sourceUrl;
      if (primaryUrl != null) meta['source_url'] = primaryUrl;

      await saveGameMetadata(v.folderPath, meta);
      // What each forum thread of this game says now counts for update
      // alerts straight away, not after the daily check.
      for (final MapEntry(key: provider, value: r) in _pickedByProvider.entries) {
        if (r != null && _matches(provider, anchor) && r.version.isNotEmpty) {
          ref.read(updateCheckProvider.notifier).noteThreadVersion(r.sourceUrl, r.version);
        }
      }

      // Download images from chosen images source
      final imgResult = imgSrc != null ? _pickedByProvider[imgSrc] : null;
      bool hasImages(MetadataResult r) =>
          r.coverUrl.isNotEmpty || r.screenshotUrls.isNotEmpty;
      if (_downloadImages && imgResult != null && hasImages(imgResult)) {
        setState(() {
          _dlDone = 0;
          _dlTotal = (imgResult.coverUrl.isNotEmpty ? 1 : 0) +
              imgResult.screenshotUrls.length;
        });
        final images = await MetadataService.downloadBestImages(
          gameFolder: v.folderPath,
          sources: [
            imgResult.withImages(cover: _coverPick, removed: _removedImages),
            ..._pickedByProvider.values
                .whereType<MetadataResult>()
                .where((r) => !identical(r, imgResult) && hasImages(r)),
          ],
          scrapingService: ref.read(scrapingServiceProvider),
          onProgress: (done, total) {
            if (mounted) setState(() { _dlDone = done; _dlTotal = total; });
          },
        );
        final notes = ref.read(notificationProvider.notifier);
        if (images.saved == 0) {
          notes.warning("The images couldn't be downloaded. Try another source.");
        } else if (images.thumbnails > 0) {
          notes.warning('Some full-size images are unavailable, so small thumbnails were saved.');
        }
      }

      // Only this game changed, so only it is read again and the window
      // closes at once; the full scan runs in the background (see
      // LibraryNotifier.refreshFolder).
      final library = ref.read(libraryProvider.notifier);
      if (await library.refreshFolder(v.folderPath)) {
        unawaited(library.scan());
      } else {
        await library.scan();
      }
      // The new image files reuse the old names: drop cached decodes and
      // rebuild the widgets showing them so they appear without a restart.
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      ref.read(imageEpochProvider.notifier).state++;
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() { _applying = false; _applyError = 'Save failed: $e'; });
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final locked = settings.lockdown || !settings.fetchMetadata;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1020, maxHeight: 700),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.bgSecondary,
            borderRadius: AppRadius.borderLg,
            border: Border.all(color: AppColors.borderLight),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.6),
                blurRadius: 40,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: AppRadius.borderLg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(
                  title: widget.group.effectiveTitle,
                  onClose: () => Navigator.of(context).pop(),
                ),
                // Local works in Lockdown, so the warning is for the online side.
                if (locked && !_local)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    color: AppColors.danger.withValues(alpha: 0.12),
                    child: Row(children: [
                      Icon(Icons.lock_outline, size: 14, color: AppColors.danger),
                      const SizedBox(width: 8),
                      Text(
                        settings.lockdown
                            ? 'Network lockdown is active — metadata search is disabled.'
                            : 'Metadata Scraping is off in Settings → Network.',
                        style: AppText.ui(fontSize: 12, color: AppColors.danger),
                      ),
                    ]),
                  ),
                _SourceTabs(local: _local, onChanged: (v) => setState(() => _local = v)),
                if (_local)
                  Expanded(child: LocalFetchPanel(group: widget.group))
                else
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // ── Left: search + provider tabs + results ──────────
                      SizedBox(
                        width: 340,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Folder names are often squashed or misspelled
                                  // ("BeingADIK"), and the sites only find exact-ish titles.
                                  Text(
                                    'Check the title is spelled the way the site spells it, or the game may not show up in the results.',
                                    style: AppText.ui(fontSize: 12, color: AppColors.textMuted, height: 1.4),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(children: [
                                    Expanded(
                                      child: _SearchField(
                                        controller: _queryCtrl,
                                        onSubmit: locked ? null : _search,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchButton(
                                      onTap: locked ? null : _search,
                                      loading: _anyLoading,
                                    ),
                                  ]),
                                ],
                              ),
                            ),
                            _ProviderTabs(
                              selected: _activeTab,
                              settings: settings,
                              loadingByProvider: _loadingByProvider,
                              pickedByProvider: _pickedByProvider,
                              onSelect: (p) => setState(() => _activeTab = p),
                            ),
                            Divider(height: 1, color: AppColors.border),
                            Expanded(
                              child: _ResultsList(
                                loading: _tabLoading,
                                results: _tabResults,
                                picked: _pickedByProvider[_activeTab],
                                error: _tabError,
                                onSelect: (r) => _pickResult(_activeTab, r),
                              ),
                            ),
                          ],
                        ),
                      ),
                      VerticalDivider(width: 1, thickness: 1, color: AppColors.border),
                      // ── Right: field mixer ──────────────────────────────
                      Expanded(
                        child: _FieldMixer(
                          locked: locked,
                          pickedByProvider: _pickedByProvider,
                          enrichingByProvider: _enrichingByProvider,
                          fieldSource: _fieldSource,
                          downloadImages: _downloadImages,
                          loginImageBytes: _loginImageBytes,
                          tagsRow: _TagsRow(
                            sources: [
                              for (final p in _curatedFirst)
                                if (_pickedByProvider[p]?.tags.isNotEmpty ?? false)
                                  (p, _tagTicked(p, _anchor), _matches(p)),
                            ],
                            merged: _mergedTags(_anchor),
                            onToggle: (p, on) => setState(() => _tagChoice[p] = on),
                          ),
                          linksRow: _LinksRow(
                            rows: [for (final r in _linkRows) (r, _linkTicked(r, _anchor))],
                            onToggle: (row, on) => setState(() => _linkChoice[row.id] = on),
                          ),
                          onSourceChange: (field, prov) => setState(() {
                            _manualFields.add(field);
                            _fieldSource[field] = prov;
                            if (field == 'images') {
                              _coverPick = null;
                              _removedImages.clear();
                            }
                          }),
                          coverPick: _coverPick,
                          removedImages: _removedImages,
                          onPickCover: (url) => setState(() => _coverPick = url),
                          onRemoveImage: (url) => setState(() => _removedImages.add(url)),
                          onToggleDownload: (v) =>
                              setState(() => _downloadImages = v),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: AppColors.border),
                if (!_local)
                _Footer(
                  anyPicked: _anyPicked,
                  applying: _applying,
                  dlDone: _dlDone,
                  dlTotal: _dlTotal,
                  applyError: _applyError,
                  onCancel: () => Navigator.of(context).pop(),
                  onApply: (_anyPicked && !_applying && !locked) ? _apply : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Header ────────────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  final String title;
  final VoidCallback onClose;
  const _Header({required this.title, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(children: [
        Icon(Icons.tune_outlined, size: 16, color: AppColors.accent),
        const SizedBox(width: 10),
        Text('Fetch Metadata',
            style: AppText.ui(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary)),
        const SizedBox(width: 6),
        Text('— $title',
            style: AppText.ui(fontSize: 13, color: AppColors.textMuted),
            overflow: TextOverflow.ellipsis),
        const Spacer(),
        IconButton(
          icon: const Icon(Icons.close, size: 18),
          color: AppColors.textSecondary,
          onPressed: onClose,
          splashRadius: 16,
          tooltip: 'Close',
        ),
      ]),
    );
  }
}

// ── Search field ──────────────────────────────────────────────────────────────

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback? onSubmit;
  const _SearchField({required this.controller, this.onSubmit});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border.all(color: AppColors.border),
        borderRadius: AppRadius.borderSm,
      ),
      child: TextField(
        controller: controller,
        style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
        decoration: const InputDecoration(
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          isDense: true,
        ),
        onSubmitted: (_) => onSubmit?.call(),
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  final VoidCallback? onTap;
  final bool loading;
  const _SearchButton({this.onTap, required this.loading});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: onTap != null ? AppColors.accent : AppColors.bgCard,
          borderRadius: AppRadius.borderSm,
        ),
        child: loading
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              )
            : const Icon(Icons.search, size: 16, color: Colors.white),
      ),
    );
  }
}

// ── Provider tabs ─────────────────────────────────────────────────────────────

class _ProviderTabs extends StatelessWidget {
  final _Provider selected;
  final AppSettings settings;
  final Map<_Provider, bool> loadingByProvider;
  final Map<_Provider, MetadataResult?> pickedByProvider;
  final ValueChanged<_Provider> onSelect;

  const _ProviderTabs({
    required this.selected,
    required this.settings,
    required this.loadingByProvider,
    required this.pickedByProvider,
    required this.onSelect,
  });

  bool _connected(_Provider prov) {
    if (!prov.requiresAuth) return true;
    final creds = settings.siteCredentials[prov.credKey] ?? {};
    if (prov == _Provider.itchio) return creds.isNotEmpty;
    return creds['connected'] == 'true' ||
        (creds['xf_session'] ?? '').isNotEmpty ||
        (creds['xf_user'] ?? '').isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      color: AppColors.bgCard,
      child: Row(
        children: _Provider.values.map((prov) {
          final active = prov == selected;
          final ok = _connected(prov);
          final loading = loadingByProvider[prov] ?? false;
          final picked = pickedByProvider[prov] != null;

          // Widths follow the labels, so no provider name gets cut off.
          return Flexible(
            flex: prov.label.length + 4,
            fit: FlexFit.tight,
            child: GestureDetector(
              onTap: () => onSelect(prov),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: active ? AppColors.accent : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        prov.label,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.ui(
                          fontSize: 11,
                          fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                          color: active ? AppColors.accent : AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    // Loading spinner or picked dot or lock
                    if (loading)
                      SizedBox(
                        width: 8, height: 8,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5, color: AppColors.accent),
                      )
                    else if (picked)
                      Container(
                        width: 6, height: 6,
                        decoration: BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                        ),
                      )
                    else if (!ok)
                      Icon(Icons.lock_outline,
                          size: 9,
                          color: AppColors.textMuted.withValues(alpha: 0.7)),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ── Results list ──────────────────────────────────────────────────────────────

class _ResultsList extends StatelessWidget {
  final bool loading;
  final List<MetadataResult> results;
  final MetadataResult? picked;
  final String? error;
  final ValueChanged<MetadataResult> onSelect;

  const _ResultsList({
    required this.loading,
    required this.results,
    required this.picked,
    required this.error,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Center(
        child: SizedBox(
          width: 24, height: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent),
        ),
      );
    }

    if (error != null && results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(error!,
            style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
      );
    }

    if (results.isEmpty) {
      return Center(
        child: Text('Search to find metadata',
            style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
      );
    }

    return ListView.builder(
      itemCount: results.length,
      itemExtent: 58,
      itemBuilder: (context, index) {
        final r = results[index];
        return _ResultItem(
          result: r,
          selected: r == picked,
          onTap: () => onSelect(r),
        );
      },
    );
  }
}

class _ResultItem extends StatefulWidget {
  final MetadataResult result;
  final bool selected;
  final VoidCallback onTap;
  const _ResultItem({required this.result, required this.selected, required this.onTap});

  @override
  State<_ResultItem> createState() => _ResultItemState();
}

class _ResultItemState extends State<_ResultItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final sel = widget.selected;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: sel
                ? AppColors.bgActive
                : _hovered
                    ? AppColors.bgCard
                    : Colors.transparent,
            border: Border(
              left: BorderSide(
                color: sel ? AppColors.accent : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                r.title,
                style: AppText.ui(
                  fontSize: 12,
                  fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                  color: sel ? AppColors.textPrimary : AppColors.textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Row(children: [
                if (r.developer.isNotEmpty) ...[
                  Flexible(
                    child: Text(r.developer,
                        style: AppText.ui(
                            fontSize: 11, color: AppColors.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 6),
                ],
                if (r.releaseDate.isNotEmpty)
                  Text(r.releaseDate,
                      style: AppText.ui(
                          fontSize: 11, color: AppColors.textMuted)),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Field Mixer ───────────────────────────────────────────────────────────────

class _FieldMixer extends StatelessWidget {
  final Map<_Provider, MetadataResult?> pickedByProvider;
  final Map<_Provider, bool> enrichingByProvider;
  final Map<String, _Provider?> fieldSource;
  final bool downloadImages;
  final void Function(String field, _Provider? prov) onSourceChange;
  final ValueChanged<bool> onToggleDownload;
  final Future<Uint8List?> Function(String url) loginImageBytes;
  final String? coverPick;
  final Set<String> removedImages;
  final ValueChanged<String> onPickCover;
  final ValueChanged<String> onRemoveImage;

  final bool locked;
  final Widget tagsRow;
  final Widget linksRow;

  const _FieldMixer({
    required this.locked,
    required this.tagsRow,
    required this.linksRow,
    required this.coverPick,
    required this.removedImages,
    required this.onPickCover,
    required this.onRemoveImage,
    required this.pickedByProvider,
    required this.enrichingByProvider,
    required this.fieldSource,
    required this.downloadImages,
    required this.onSourceChange,
    required this.onToggleDownload,
    required this.loginImageBytes,
  });

  bool _hasData(String field, MetadataResult r) => switch (field) {
        'title'     => r.title.isNotEmpty,
        'developer' => r.developer.isNotEmpty,
        'synopsis'  => r.synopsis.isNotEmpty,
        'tags'      => r.tags.isNotEmpty,
        'images'    => r.coverUrl.isNotEmpty || r.screenshotUrls.isNotEmpty,
        _           => false,
      };

  @override
  Widget build(BuildContext context) {
    final anyPicked = pickedByProvider.values.any((r) => r != null);

    if (!anyPicked) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.tune_outlined, size: 32, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(locked ? 'Metadata search is off' : 'Searching all providers…',
                style: AppText.ui(fontSize: 13, color: AppColors.textMuted)),
            const SizedBox(height: 4),
            Text(locked ? 'Go online in Settings to compare sources.' : 'Field mixer will populate as results arrive',
                style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
          ],
        ),
      );
    }

    final imgSrc = fieldSource['images'];
    final imgResult = imgSrc != null ? pickedByProvider[imgSrc] : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Mixer explanation ──────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: AppColors.bgCard,
              borderRadius: AppRadius.borderSm,
              border: Border.all(color: AppColors.border),
            ),
            child: Row(children: [
              Icon(Icons.info_outline, size: 12, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Text(
                'Click a source to use it for a field. Tags and creator links can come from several.',
                style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
              ),
            ]),
          ),

          // ── Text field rows ────────────────────────────────────────────────
          _MixerRow(
            field: 'title',
            label: 'Title',
            pickedByProvider: pickedByProvider,
            enrichingByProvider: enrichingByProvider,
            fieldSource: fieldSource,
            hasData: _hasData,
            onSourceChange: onSourceChange,
            valueWidget: (r) => Text(
              r.title,
              style: AppText.ui(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),

          const _MixerDivider(),

          _MixerRow(
            field: 'developer',
            label: 'Developer',
            pickedByProvider: pickedByProvider,
            enrichingByProvider: enrichingByProvider,
            fieldSource: fieldSource,
            hasData: _hasData,
            onSourceChange: onSourceChange,
            valueWidget: (r) => Text(
              r.developer,
              style: AppText.ui(fontSize: 12, color: AppColors.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),

          const _MixerDivider(),

          _MixerRow(
            field: 'synopsis',
            label: 'Synopsis',
            pickedByProvider: pickedByProvider,
            enrichingByProvider: enrichingByProvider,
            fieldSource: fieldSource,
            hasData: _hasData,
            onSourceChange: onSourceChange,
            valueWidget: (r) => Text(
              r.synopsis,
              style: AppText.ui(
                  fontSize: 12, height: 1.5, color: AppColors.textSecondary),
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
            ),
          ),

          const _MixerDivider(),

          tagsRow,

          const _MixerDivider(),

          linksRow,

          const _MixerDivider(),

          // ── Images row ─────────────────────────────────────────────────────
          _ImagesRow(
            pickedByProvider: pickedByProvider,
            enrichingByProvider: enrichingByProvider,
            fieldSource: fieldSource,
            imgResult: imgResult,
            imgSrc: imgSrc,
            hasData: _hasData,
            downloadImages: downloadImages,
            onSourceChange: onSourceChange,
            onToggleDownload: onToggleDownload,
            loginImageBytes: loginImageBytes,
            coverPick: coverPick,
            removedImages: removedImages,
            onPickCover: onPickCover,
            onRemoveImage: onRemoveImage,
          ),

          // ── Source links ───────────────────────────────────────────────────
          const _MixerDivider(),
          _SourceLinks(pickedByProvider: pickedByProvider),
        ],
      ),
    );
  }
}

// ── Mixer Row ─────────────────────────────────────────────────────────────────

class _MixerRow extends StatelessWidget {
  final String field;
  final String label;
  final Map<_Provider, MetadataResult?> pickedByProvider;
  final Map<_Provider, bool> enrichingByProvider;
  final Map<String, _Provider?> fieldSource;
  final bool Function(String field, MetadataResult r) hasData;
  final void Function(String field, _Provider? prov) onSourceChange;
  final Widget Function(MetadataResult r) valueWidget;

  const _MixerRow({
    required this.field,
    required this.label,
    required this.pickedByProvider,
    required this.enrichingByProvider,
    required this.fieldSource,
    required this.hasData,
    required this.onSourceChange,
    required this.valueWidget,
  });

  @override
  Widget build(BuildContext context) {
    final currentSrc = fieldSource[field];
    final currentResult = currentSrc != null ? pickedByProvider[currentSrc] : null;
    final isEnrichingCurrent =
        currentSrc != null && (enrichingByProvider[currentSrc] ?? false);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Label + pills row
          Row(
            children: [
              SizedBox(
                width: 76,
                child: Text(
                  label,
                  style: AppText.ui(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              _NonePill(
                field: field,
                fieldSource: fieldSource,
                onTap: onSourceChange,
              ),
              ..._Provider.values.map((prov) => _ProviderPill(
                    field: field,
                    prov: prov,
                    pickedByProvider: pickedByProvider,
                    enrichingByProvider: enrichingByProvider,
                    fieldSource: fieldSource,
                    hasData: hasData,
                    onTap: onSourceChange,
                  )),
              if (isEnrichingCurrent) ...[
                const SizedBox(width: 6),
                SizedBox(
                  width: 10, height: 10,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.5, color: AppColors.accent),
                ),
              ],
            ],
          ),
          const SizedBox(height: 7),
          // Value
          if (currentResult != null && hasData(field, currentResult))
            valueWidget(currentResult)
          else
            Text('—',
                style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

// ── Tags (combined) ───────────────────────────────────────────────────────────

/// Tags from every ticked source, combined (#43). A source that isn't this
/// game starts unticked.
class _TagsRow extends StatelessWidget {
  /// Each source with tags: whether it's ticked, and whether it passed the
  /// same-game check.
  final List<(_Provider, bool, bool)> sources;
  final List<MergedTag> merged;
  final void Function(_Provider, bool) onToggle;
  const _TagsRow({required this.sources, required this.merged, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            SizedBox(
              width: 76,
              child: Text('Tags',
                  style: AppText.ui(
                      fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textMuted, letterSpacing: 0.8)),
            ),
            for (final (p, on, same) in sources)
              Tooltip(
                message: same ? '${p.label}: same game' : '${p.label} picked a result that may be another game',
                child: GestureDetector(
                  onTap: () => onToggle(p, !on),
                  child: Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: on ? AppColors.accent : AppColors.bgCard,
                      borderRadius: AppRadius.borderSm,
                      border: Border.all(color: on ? AppColors.accent : AppColors.border),
                    ),
                    child: Text(
                      same ? p.shortLabel : '${p.shortLabel} ?',
                      style: AppText.ui(
                          fontSize: 11,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                          color: on ? Colors.white : AppColors.textSecondary),
                    ),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 7),
          if (merged.isEmpty)
            Text('—', style: AppText.ui(fontSize: 12, color: AppColors.textMuted))
          else
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final t in merged.take(40))
                  Tooltip(message: t.sources.join(', '), child: _TagChip(label: t.tag)),
              ],
            ),
        ],
      ),
    );
  }
}

// ── Creator links (chosen one by one) ─────────────────────────────────────────

/// One row per creator link, ticked by default only when it was found where
/// the developer is named, by a source that is this game (#43).
/// Creator links, folded by default: the ticked defaults are what most people
/// want, and the full list is there to open for anyone who wants to choose.
class _LinksRow extends StatefulWidget {
  final List<(LinkRow, bool)> rows;
  final void Function(LinkRow, bool) onToggle;
  const _LinksRow({required this.rows, required this.onToggle});

  @override
  State<_LinksRow> createState() => _LinksRowState();
}

class _LinksRowState extends State<_LinksRow> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final onToggle = widget.onToggle;
    final picked = [for (final (r, on) in rows) if (on) r.platform];
    final summary = rows.isEmpty
        ? 'none found'
        : picked.isEmpty
            ? 'none picked, ${rows.length} found'
            : '${picked.join(', ')}${rows.length > picked.length ? '  ·  ${rows.length - picked.length} more found' : ''}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: rows.isEmpty ? null : () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Text('Creator links',
                    style: AppText.ui(
                        fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textMuted, letterSpacing: 0.8)),
                if (rows.isNotEmpty)
                  Icon(_open ? Icons.expand_more : Icons.chevron_right, size: 16, color: AppColors.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(summary,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.ui(fontSize: 12, color: AppColors.textSecondary)),
                ),
              ]),
            ),
          ),
          if (_open && rows.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('One per platform is saved; the first ticked one wins.',
                style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
            const SizedBox(height: 4),
            for (final (row, on) in rows)
              InkWell(
                onTap: () => onToggle(row, !on),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Row(children: [
                    SizedBox(
                      width: 28,
                      height: 24,
                      child: Checkbox(
                        value: on,
                        visualDensity: VisualDensity.compact,
                        activeColor: AppColors.accent,
                        onChanged: (v) => onToggle(row, v ?? false),
                      ),
                    ),
                    SizedBox(
                      width: 104,
                      child: Text(row.platform,
                          style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
                          overflow: TextOverflow.ellipsis),
                    ),
                    Expanded(
                      child: Text(row.url,
                          style: AppText.mono(fontSize: 11, color: AppColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 8),
                    Text('${row.source} · ${row.where.label}',
                        style: AppText.ui(
                            fontSize: 11, color: row.where.trusted ? AppColors.textMuted : AppColors.warning)),
                  ]),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ── Images Row ────────────────────────────────────────────────────────────────

class _ImagesRow extends StatelessWidget {
  final Map<_Provider, MetadataResult?> pickedByProvider;
  final Map<_Provider, bool> enrichingByProvider;
  final Map<String, _Provider?> fieldSource;
  final MetadataResult? imgResult;
  final _Provider? imgSrc;
  final bool Function(String field, MetadataResult r) hasData;
  final bool downloadImages;
  final void Function(String field, _Provider? prov) onSourceChange;
  final ValueChanged<bool> onToggleDownload;
  final Future<Uint8List?> Function(String url) loginImageBytes;
  final String? coverPick;
  final Set<String> removedImages;
  final ValueChanged<String> onPickCover;
  final ValueChanged<String> onRemoveImage;

  const _ImagesRow({
    required this.coverPick,
    required this.removedImages,
    required this.onPickCover,
    required this.onRemoveImage,
    required this.pickedByProvider,
    required this.enrichingByProvider,
    required this.fieldSource,
    required this.imgResult,
    required this.imgSrc,
    required this.hasData,
    required this.downloadImages,
    required this.onSourceChange,
    required this.onToggleDownload,
    required this.loginImageBytes,
  });

  /// A preview tile's image. Login-only images (LewdCorner attachments) use
  /// the post's public thumbnail when it has one; full-size embeds (e.g. a
  /// LewdCorner cover) have none, so their bytes come through the logged-in
  /// WebView. Apply always downloads the full-size image.
  Widget _previewImage(String url, double width, double height) {
    Widget broken() => Container(
          width: width,
          height: height,
          color: AppColors.bgCard,
          child: Icon(Icons.broken_image_outlined,
              size: 18, color: AppColors.textMuted),
        );

    final preview = imgResult?.previewUrls[url];
    if (preview == null && MetadataService.isLoginOnlyImage(url)) {
      return FutureBuilder<Uint8List?>(
        future: loginImageBytes(url),
        builder: (context, snap) {
          final bytes = snap.data;
          if (bytes != null) {
            return Image.memory(bytes,
                width: width,
                height: height,
                fit: BoxFit.cover,
                errorBuilder: (ctx2, e, st) => broken());
          }
          if (snap.connectionState != ConnectionState.done) {
            return Container(
              width: width,
              height: height,
              color: AppColors.bgCard,
              alignment: Alignment.center,
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                    strokeWidth: 1.5, color: AppColors.accent),
              ),
            );
          }
          return broken();
        },
      );
    }
    return Image.network(preview ?? url,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (ctx2, e, st) => broken());
  }

  @override
  Widget build(BuildContext context) {
    final isEnriching = imgSrc != null && (enrichingByProvider[imgSrc] ?? false);
    final arranged = imgResult?.withImages(cover: coverPick, removed: removedImages);
    final allUrls = [
      if (arranged?.coverUrl.isNotEmpty == true) arranged!.coverUrl,
      ...?arranged?.screenshotUrls,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            SizedBox(
              width: 76,
              child: Text(
                'Images',
                style: AppText.ui(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            _NonePill(
              field: 'images',
              fieldSource: fieldSource,
              onTap: onSourceChange,
            ),
            ..._Provider.values.map((prov) => _ProviderPill(
                  field: 'images',
                  prov: prov,
                  pickedByProvider: pickedByProvider,
                  enrichingByProvider: enrichingByProvider,
                  fieldSource: fieldSource,
                  hasData: hasData,
                  onTap: onSourceChange,
                )),
            if (isEnriching) ...[
              const SizedBox(width: 6),
              SizedBox(
                width: 10, height: 10,
                child: CircularProgressIndicator(
                    strokeWidth: 1.5, color: AppColors.accent),
              ),
            ],
            const Spacer(),
            // Download toggle (inline with images row header)
            GestureDetector(
              onTap: () => onToggleDownload(!downloadImages),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                  width: 14, height: 14,
                  child: Checkbox(
                    value: downloadImages,
                    onChanged: (v) => onToggleDownload(v ?? true),
                    activeColor: AppColors.accent,
                    side: BorderSide(color: AppColors.border, width: 1),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 5),
                Text('Download',
                    style: AppText.ui(
                        fontSize: 11, color: AppColors.textSecondary)),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          if (allUrls.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('Click an image to make it the cover. ✕ leaves it out.',
                  style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
            ),
          if (allUrls.isNotEmpty)
            SizedBox(
              height: 200,
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(allUrls.length, (i) {
                    final isCover = i == 0;
                    const imgH = 110.0;
                    final imgW = isCover ? 78.0 : 156.0;
                    return Stack(
                      children: [
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => onPickCover(allUrls[i]),
                            child: ClipRRect(
                              borderRadius: AppRadius.borderSm,
                              child: _previewImage(allUrls[i], imgW, imgH),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 3,
                          right: 3,
                          child: Tooltip(
                            message: 'Leave this image out',
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => onRemoveImage(allUrls[i]),
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: AppRadius.borderSm,
                                  ),
                                  child: const Icon(Icons.close, size: 11, color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (isCover)
                          Positioned(
                            bottom: 4, left: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: AppRadius.borderSm,
                              ),
                              child: Text('Cover',
                                  style: AppText.ui(
                                      fontSize: 7,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white)),
                            ),
                          ),
                      ],
                    );
                  }),
                ),
              ),
            )
          else if (isEnriching)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                SizedBox(
                    width: 12, height: 12,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.5, color: AppColors.accent)),
                const SizedBox(width: 8),
                Text('Fetching images…',
                    style: AppText.ui(
                        fontSize: 11, color: AppColors.textMuted)),
              ]),
            )
          else
            Text('—', style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

// ── None pill ─────────────────────────────────────────────────────────────────

class _NonePill extends StatelessWidget {
  final String field;
  final Map<String, _Provider?> fieldSource;
  final void Function(String field, _Provider? prov) onTap;

  const _NonePill({
    required this.field,
    required this.fieldSource,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = fieldSource[field] == null;

    return GestureDetector(
      onTap: () => onTap(field, null),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.bgCard : Colors.transparent,
          borderRadius: AppRadius.borderSm,
          border: Border.all(
            color: isSelected
                ? AppColors.textMuted
                : AppColors.border.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          'None',
          style: AppText.ui(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
            color: isSelected
                ? AppColors.textSecondary
                : AppColors.textMuted.withValues(alpha: 0.55),
          ),
        ),
      ),
    );
  }
}

// ── Provider pill ─────────────────────────────────────────────────────────────

class _ProviderPill extends StatelessWidget {
  final String field;
  final _Provider prov;
  final Map<_Provider, MetadataResult?> pickedByProvider;
  final Map<_Provider, bool> enrichingByProvider;
  final Map<String, _Provider?> fieldSource;
  final bool Function(String field, MetadataResult r) hasData;
  final void Function(String field, _Provider? prov) onTap;

  const _ProviderPill({
    required this.field,
    required this.prov,
    required this.pickedByProvider,
    required this.enrichingByProvider,
    required this.fieldSource,
    required this.hasData,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final result = pickedByProvider[prov];
    // Don't render pill if provider has no picked result yet
    if (result == null) return const SizedBox.shrink();

    final hasFieldData = hasData(field, result);
    final isSelected = fieldSource[field] == prov;
    final isEnriching = enrichingByProvider[prov] ?? false;
    final tappable = hasFieldData && !isEnriching;

    return GestureDetector(
      onTap: tappable ? () => onTap(field, prov) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.accent
              : hasFieldData
                  ? AppColors.bgCard
                  : Colors.transparent,
          borderRadius: AppRadius.borderSm,
          border: Border.all(
            color: isSelected
                ? AppColors.accent
                : hasFieldData
                    ? AppColors.border
                    : AppColors.border.withValues(alpha: 0.25),
          ),
        ),
        child: isEnriching && isSelected
            ? const SizedBox(
                width: 20, height: 10,
                child: Center(
                  child: SizedBox(
                    width: 8, height: 8,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.2, color: Colors.white),
                  ),
                ),
              )
            : Text(
                prov.shortLabel,
                style: AppText.ui(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
                  color: isSelected
                      ? Colors.white
                      : hasFieldData
                          ? AppColors.textSecondary
                          : AppColors.textMuted.withValues(alpha: 0.35),
                ),
              ),
      ),
    );
  }
}

// ── Source links ──────────────────────────────────────────────────────────────

class _SourceLinks extends StatelessWidget {
  final Map<_Provider, MetadataResult?> pickedByProvider;
  const _SourceLinks({required this.pickedByProvider});

  @override
  Widget build(BuildContext context) {
    final links = <({String label, String url})>[];
    for (final prov in _Provider.values) {
      final r = pickedByProvider[prov];
      if (r != null && r.sourceUrl.isNotEmpty) {
        links.add((label: prov.label, url: r.sourceUrl));
      }
    }
    if (links.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Sources',
              style: AppText.ui(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                  letterSpacing: 0.8)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: links.map((l) => GestureDetector(
              onTap: () {
                final uri = Uri.tryParse(l.url);
                if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
              },
              child: Text(
                l.label,
                style: AppText.ui(
                    fontSize: 11,
                    color: AppColors.accent,
                    decoration: TextDecoration.underline,
                    decorationColor: AppColors.accent),
              ),
            )).toList(),
          ),
        ],
      ),
    );
  }
}

// ── Mixer divider ─────────────────────────────────────────────────────────────

class _MixerDivider extends StatelessWidget {
  const _MixerDivider();

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, color: AppColors.border);
}

// ── Tag chip ──────────────────────────────────────────────────────────────────

class _TagChip extends StatelessWidget {
  final String label;
  const _TagChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border.all(color: AppColors.borderLight),
        borderRadius: AppRadius.borderSm,
      ),
      child: Text(label,
          style: AppText.ui(fontSize: 11, color: AppColors.textSecondary)),
    );
  }
}

// ── Footer ────────────────────────────────────────────────────────────────────

class _Footer extends StatelessWidget {
  final bool anyPicked;
  final bool applying;
  final int dlDone;
  final int dlTotal;
  final String? applyError;
  final VoidCallback onCancel;
  final VoidCallback? onApply;

  const _Footer({
    required this.anyPicked,
    required this.applying,
    required this.dlDone,
    required this.dlTotal,
    this.applyError,
    required this.onCancel,
    required this.onApply,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (applyError != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.08),
                border:
                    Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                borderRadius: AppRadius.borderSm,
              ),
              child: Row(children: [
                Icon(Icons.error_outline, size: 13, color: AppColors.danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(applyError!,
                      style: AppText.ui(
                          fontSize: 11, color: AppColors.danger)),
                ),
              ]),
            ),
          ],
          Row(children: [
            // Image download progress
            if (applying && dlTotal > 0) ...[
              SizedBox(
                width: 120,
                child: LinearProgressIndicator(
                  value: dlDone / dlTotal,
                  color: AppColors.accent,
                  backgroundColor: AppColors.border,
                ),
              ),
              const SizedBox(width: 8),
              Text('$dlDone / $dlTotal images',
                  style: AppText.ui(
                      fontSize: 11, color: AppColors.textMuted)),
            ],
            const Spacer(),
            _FooterBtn(label: 'Cancel', onTap: onCancel),
            const SizedBox(width: 8),
            _FooterBtn(
              label: applying ? 'Applying…' : 'Apply Mix',
              primary: true,
              onTap: onApply,
            ),
          ]),
        ],
      ),
    );
  }
}

class _FooterBtn extends StatefulWidget {
  final String label;
  final bool primary;
  final VoidCallback? onTap;
  const _FooterBtn({required this.label, this.primary = false, this.onTap});

  @override
  State<_FooterBtn> createState() => _FooterBtnState();
}

class _FooterBtnState extends State<_FooterBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            color: widget.primary
                ? (enabled
                    ? (_hovered ? AppColors.accentLight : AppColors.accent)
                    : AppColors.bgCard)
                : (_hovered ? AppColors.bgActive : AppColors.bgSecondary),
            border: Border.all(
              color: widget.primary && enabled
                  ? AppColors.accent
                  : AppColors.border,
            ),
            borderRadius: AppRadius.borderMd,
          ),
          child: Text(
            widget.label,
            style: AppText.ui(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: widget.primary && enabled
                  ? Colors.white
                  : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Local (this game's files) first, then the online sources.
class _SourceTabs extends StatelessWidget {
  final bool local;
  final ValueChanged<bool> onChanged;
  const _SourceTabs({required this.local, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget tab(String label, String hint, bool on, VoidCallback onTap) => Expanded(
          child: InkWell(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: on ? AppColors.accent : AppColors.border, width: on ? 2 : 1)),
              ),
              child: Column(
                children: [
                  Text(label,
                      style: AppText.ui(
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                          color: on ? AppColors.textPrimary : AppColors.textSecondary)),
                  Text(hint, style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
                ],
              ),
            ),
          ),
        );
    return Row(
      children: [
        tab('Local', "This game's files, works offline", local, () => onChanged(true)),
        tab('Online', 'VNDB, F95Zone, LewdCorner, Azkosel\'s, itch.io', !local, () => onChanged(false)),
      ],
    );
  }
}

/// A game's saved info, read on a background isolate within a time limit
/// (#62). Top-level, so only the path is sent to the isolate.
Future<Map<String, dynamic>> _loadMetaInBackground(String folder) =>
    FolderReach.run(folder, () => loadGameMetadata(Directory(folder)));
