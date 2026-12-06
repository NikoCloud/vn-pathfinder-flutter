import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme.dart';

/// Release notes and the changelog are Markdown. This shows headings,
/// bullets and plain lines, with bold and code kept and links shown as their
/// text, rather than pulling in a renderer.
class ReleaseNotes extends StatelessWidget {
  final String notes;
  const ReleaseNotes(this.notes, {super.key});

  @override
  Widget build(BuildContext context) {
    if (notes.trim().isEmpty) {
      return Text('No release notes.', style: AppText.ui(fontSize: 13, color: AppColors.textMuted));
    }
    final body = AppText.ui(fontSize: 13, color: AppColors.textSecondary, height: 1.45);
    final lines = <Widget>[];
    for (final raw in notes.replaceAll('\r', '').split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        lines.add(const SizedBox(height: 6));
        continue;
      }
      final heading = RegExp(r'^#{1,6}\s+(.*)').firstMatch(line);
      final bullet = RegExp(r'^(\s*)[-*]\s+(.*)').firstMatch(line);
      if (heading != null) {
        lines.add(Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Text.rich(TextSpan(children: inlineSpans(heading[1]!)),
              style: AppText.ui(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        ));
      } else if (bullet != null) {
        lines.add(Padding(
          padding: EdgeInsets.only(left: 4.0 + bullet[1]!.length * 6, bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('•  ', style: AppText.ui(fontSize: 13, color: AppColors.textMuted)),
            Expanded(child: Text.rich(TextSpan(children: inlineSpans(bullet[2]!)), style: body)),
          ]),
        ));
      } else {
        lines.add(Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Text.rich(TextSpan(children: inlineSpans(line)), style: body),
        ));
      }
    }
    return SelectionArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines));
  }
}

/// [s]'s Markdown emphasis as spans: **bold** and `code` styled, links as
/// their text, other marks dropped.
List<InlineSpan> inlineSpans(String s) {
  s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!).replaceAll('__', '');
  final spans = <InlineSpan>[];
  final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
  var at = 0;
  for (final m in re.allMatches(s)) {
    if (m.start > at) spans.add(TextSpan(text: s.substring(at, m.start)));
    spans.add(m[1] != null
        ? TextSpan(text: m[1], style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.textPrimary))
        : TextSpan(text: m[2], style: AppText.mono(fontSize: 12)));
    at = m.end;
  }
  if (at < s.length) spans.add(TextSpan(text: s.substring(at)));
  return spans;
}

/// One version's part of CHANGELOG.md.
class ChangelogSection {
  final String title;
  final String body;
  const ChangelogSection(this.title, this.body);
}

/// CHANGELOG.md's versions, newest first, as written. The text before the
/// first version is left out.
List<ChangelogSection> changelogSections(String md) {
  final out = <ChangelogSection>[];
  String? title;
  final body = StringBuffer();
  void flush() {
    if (title != null) out.add(ChangelogSection(title, body.toString().trim()));
    body.clear();
  }

  for (final line in md.replaceAll('\r', '').split('\n')) {
    final m = RegExp(r'^##\s+(.*)').firstMatch(line);
    if (m != null) {
      flush();
      title = m[1]!.trim();
    } else if (title != null) {
      body.writeln(line);
    }
  }
  flush();
  return out;
}

/// The changelog that came with this copy of the app (bundled, so it reads
/// offline and matches the version you have).
final changelogProvider = FutureProvider<List<ChangelogSection>>((ref) async {
  return changelogSections(await rootBundle.loadString('CHANGELOG.md'));
});

/// Every version's changes, the newest open, older ones a click away.
class ChangelogView extends ConsumerStatefulWidget {
  const ChangelogView({super.key});

  @override
  ConsumerState<ChangelogView> createState() => _ChangelogViewState();
}

class _ChangelogViewState extends ConsumerState<ChangelogView> {
  final _open = <int>{0};

  @override
  Widget build(BuildContext context) {
    return ref.watch(changelogProvider).when(
          loading: () => const SizedBox.shrink(),
          error: (_, _) => Text("The changelog couldn't be read.",
              style: AppText.ui(fontSize: 13, color: AppColors.textMuted)),
          data: (sections) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < sections.length; i++) ...[
                InkWell(
                  borderRadius: AppRadius.borderSm,
                  onTap: () => setState(() => _open.contains(i) ? _open.remove(i) : _open.add(i)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                    child: Row(children: [
                      Icon(_open.contains(i) ? Icons.expand_more : Icons.chevron_right,
                          size: 18, color: AppColors.textMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(sections[i].title,
                            style: AppText.ui(
                                fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                      ),
                    ]),
                  ),
                ),
                if (_open.contains(i))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 4, 10),
                    child: ReleaseNotes(sections[i].body),
                  ),
              ],
            ],
          ),
        );
  }
}
