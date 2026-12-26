import '../models/game_group.dart';
import '../providers/downloads_provider.dart';
import '../providers/game_details_provider.dart' show ThreadSource;
import '../providers/get_provider.dart';
import '../utils/formatters.dart' show fmtVersion;
import '../widgets/game/game_actions.dart' show siteName;
import 'remote_page.dart' show remoteShotKey;
import 'thread_parser.dart' show ThreadDownloads, ThreadLink;

/// A download link's id on the phone. Its address stays here.
String remoteLinkKey(String url) => remoteShotKey(url);

/// The key that opens the thread itself, when its links can't be read.
const remoteThreadKey = 'thread';

/// The Get sheet for the phone (#82): the PC's own choices, in its words.
/// [links] is null while the thread is being read.
Map<String, dynamic> remoteGet(
  String id, {
  required String title,
  required String version,
  required List<ThreadSource> sources,
  required ThreadSource source,
  required Map<String, String> versions,
  required List<ThreadLink>? links,
  required bool keepOld,
  GameGroup? group,
}) {
  final note = behindNote(source, sources, versions);
  final installed = group?.latestVersion;
  final otherChapter = isOtherChapter(version, installed);
  final onePage = links != null && links.length == 1 && links.single.host == 'Download page';
  final platforms = ThreadDownloads(links: links ?? const []).platforms;
  return {
    't': 'get',
    'id': id,
    'title': title,
    'version': version.isEmpty ? '' : fmtVersion(version),
    'loading': links == null,
    'sites': [
      for (final s in sources) {'id': s.source, 'label': siteChoice(s, versions)},
    ],
    'site': source.source,
    'note': note?.text ?? '',
    'warn': note?.warn ?? false,
    'text': links == null
        ? ''
        : links.isEmpty
        ? noLinksNote
        : onePage
        ? '${siteName(source.source)} keeps its links on one page.'
        : '',
    'platforms': [
      if (links != null && links.isEmpty)
        {
          'name': '',
          'links': [
            {'key': remoteThreadKey, 'label': 'Open the thread'},
          ],
        },
      for (final p in platforms)
        {
          'name': onePage || (p.isEmpty && platforms.length == 1) ? '' : (p.isEmpty ? 'Other' : p),
          'links': [
            for (final l in links!)
              if (l.platform == p) {'key': remoteLinkKey(l.url), 'label': onePage ? 'Open the download page' : l.host},
          ],
        },
    ],
    'installed': group == null || installed == null
        ? null
        : {
            'note': otherChapter ? otherChapterNote(installed) : '',
            'options': [
              for (final (choice, label) in oldVersionChoices(group, installed)) {'id': choice.name, 'label': label},
            ],
            'picked': (keepOld || otherChapter ? OldVersion.keep : OldVersion.remove).name,
            'help': oldVersionHelp,
          },
    'footer': getFooter,
  };
}

/// The downloads for the phone, as the PC's corner dock shows them.
Map<String, dynamic> remoteDownloads(List<DownloadJob> jobs, List<GameGroup> groups) => {
  't': 'downloads',
  'jobs': [
    for (final j in jobs.where((j) => j.docked))
      {
        'id': j.id,
        'title': j.title,
        'status': downloadStatus(j),
        // Whole percents: the phone is told of a change, not of every byte.
        'progress': j.progress == null ? null : (j.progress! * 100).round() / 100,
        'active': j.active,
        'failed': j.stage == JobStage.failed,
        'ask': j.stage == JobStage.asking,
        'cancel': j.stage == JobStage.downloading,
        'game': j.stage == JobStage.ready ? gameOfJob(j, groups)?.baseKey : null,
      },
  ],
};
