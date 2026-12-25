import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/feed_item.dart';
import '../services/release_history.dart';
import '../services/update_check_service.dart';
import '../services/withheld.dart';
import 'feed_view_provider.dart' show withSharedTags;

/// The permanent release history (see [ReleaseHistory]), filled by the Feed.
/// Saved a few seconds after it changes, so a refresh writes once.
class ReleaseHistoryStore extends ChangeNotifier {
  final ReleaseHistory history;
  ReleaseHistoryStore(this.history);

  Timer? _save;

  void record(Iterable<RawFeedItem> items) {
    if (history.record(items)) _changed();
  }

  /// Notes which of the Feed's [items] are left out, by their tags on every
  /// site. An item without tags, or with one that has no name yet, isn't
  /// judged.
  void check(List<RawFeedItem> items) {
    final shared = withSharedTags(items, items);
    final threads = <(String, int), bool>{};
    for (final (i, item) in items.indexed) {
      final id = UpdateCheckService.threadId(item.url);
      if (id == null) continue;
      final key = (item.source, id);
      if (isWithheld(shared[i].tags)) {
        threads[key] = true;
      } else if (item.tags.isNotEmpty && item.tags.length >= item.tagIds.length) {
        threads.putIfAbsent(key, () => false);
      }
    }
    if (history.mark(threads)) _changed();
  }

  void _changed() {
    notifyListeners();
    _save?.cancel();
    _save = Timer(const Duration(seconds: 5), history.save);
  }

  @override
  void dispose() {
    if (_save?.isActive ?? false) {
      _save!.cancel();
      history.save();
    }
    super.dispose();
  }
}

final releaseHistoryProvider = ChangeNotifierProvider<ReleaseHistoryStore>((ref) => ReleaseHistoryStore(ReleaseHistory.load()));
