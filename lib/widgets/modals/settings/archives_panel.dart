part of '../settings_modal.dart';

// ══════════════════════════════════════════════════════════════════════════════
// ARCHIVES PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _ArchivesPanel extends ConsumerWidget {
  const _ArchivesPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final sevenZipOk = findSevenZip() != null;

    return _PanelScroll(children: [
      _SettingGroup(title: 'Requirements', children: [
        _SettingRow(
          label: '7-Zip Status',
          subtitle: 'Required for .rar and .7z archives',
          trailing: sevenZipOk
              ? Text('✓ Installed',
                  style: AppText.ui(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.accent))
              : Text('✕ Not found',
                  style: AppText.ui(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.danger)),
        ),
      ]),
      _SettingGroup(title: 'Extraction', children: [
        _SettingRow(
          label: 'Simultaneous Extractions',
          subtitle: 'Number of concurrent extraction jobs',
          trailing: _SliderRow(
            value: settings.concurrentExtractions.toDouble(),
            min: 1,
            max: 4,
            divisions: 3,
            label: '${settings.concurrentExtractions}',
            onChanged: (v) =>
                notifier.setConcurrentExtractions(v.round()),
          ),
        ),
        _SettingRow(
          label: 'Delete After Extract',
          subtitle: 'Auto-delete .zip archives after successful extraction',
          trailing: _ToggleSwitch(
            value: settings.deleteAfterExtract,
            onChanged: notifier.setDeleteAfterExtract,
          ),
        ),
      ]),
    ]);
  }
}
