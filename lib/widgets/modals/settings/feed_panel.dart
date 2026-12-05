part of '../settings_modal.dart';

// ══════════════════════════════════════════════════════════════════════════════
// FEED PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _FeedPanel extends ConsumerWidget {
  const _FeedPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return _PanelScroll(children: [
      _SettingGroup(title: 'Feed', children: [
        _SettingRow(
          label: 'Enable Feed',
          subtitle: 'Show the Feed tab and allow background refresh.',
          trailing: _ToggleSwitch(
            value: s.feedEnabled,
            onChanged: (v) {
              notifier.setFeedEnabled(v);
              ref.read(feedProvider.notifier).updateSchedule(v, s.feedRefreshHours);
            },
          ),
        ),
        _SettingRow(
          label: 'Auto-Refresh Interval',
          subtitle: 'How often to fetch new items in the background.',
          trailing: DropdownButton<int>(
            value: s.feedRefreshHours,
            dropdownColor: AppColors.bgCard,
            style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
            underline: const SizedBox(),
            items: const [
              DropdownMenuItem(value: 0,  child: Text('Manual only')),
              DropdownMenuItem(value: 6,  child: Text('Every 6 hours')),
              DropdownMenuItem(value: 12, child: Text('Every 12 hours')),
              DropdownMenuItem(value: 24, child: Text('Every 24 hours')),
            ],
            onChanged: (v) {
              if (v == null) return;
              notifier.setFeedRefreshHours(v);
              ref.read(feedProvider.notifier).updateSchedule(s.feedEnabled, v);
            },
          ),
        ),
      ]),

      _SettingGroup(title: 'Sites', children: [
        _SettingRow(
          label: 'F95Zone',
          subtitle: 'Logging in under Network gives fuller details.',
          trailing: _ToggleSwitch(
            value: s.feedSourceF95,
            onChanged: notifier.setFeedSourceF95,
          ),
        ),
        _SettingRow(
          label: 'LewdCorner',
          subtitle: 'Logging in under Network gives fuller details.',
          trailing: _ToggleSwitch(
            value: s.feedSourceLC,
            onChanged: notifier.setFeedSourceLC,
          ),
        ),
        _SettingRow(
          label: "Azkosel's Corner",
          subtitle: 'Games and Forbidden Haven forums.',
          trailing: _ToggleSwitch(
            value: s.feedSourceAzc,
            onChanged: notifier.setFeedSourceAzc,
          ),
        ),
      ]),

      _SettingGroup(title: 'Discord (coming soon)', children: [
        _SettingRow(
          label: 'Discord channels',
          subtitle: 'Announcements from Discord servers will join the Feed in a later release.',
          trailing: const SizedBox(),
        ),
      ]),

    ]);
  }
}
