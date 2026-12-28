part of '../settings_modal.dart';

// ══════════════════════════════════════════════════════════════════════════════
// ABOUT PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _AboutPanel extends StatelessWidget {
  const _AboutPanel();

  @override
  Widget build(BuildContext context) {
    return _PanelScroll(children: [
      Center(
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.accent, AppColors.accentDim],
                ),
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: Text(
                'VP',
                style: AppText.ui(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'VN Pathfinder',
              style: AppText.ui(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              isDevBuild ? 'Version $appVersion, development build' : 'Version $appVersion',
              style: AppText.ui(
                  fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            const _UpdateRow(),
            const SizedBox(height: 8),
            VpButton(
              label: "What's new in ${currentWhatsNew.version}",
              icon: Icons.auto_awesome_outlined,
              tone: VpTone.quiet,
              small: true,
              onTap: () {
                Navigator.of(context).pop(); // Settings closes so the screen shows
                ProviderScope.containerOf(context, listen: false).read(whatsNewProvider.notifier).show();
              },
            ),
            const SizedBox(height: 8),
            // Opened in your own browser, and only when clicked.
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                VpButton(
                  label: 'Join the Discord',
                  icon: Icons.forum_outlined,
                  small: true,
                  tooltip: 'Questions, ideas and feedback. Opens in your browser',
                  onTap: () => launchWebUrl(AppUpdateService.discordInvite),
                ),
                VpButton(
                  label: 'Report a problem',
                  icon: Icons.bug_report_outlined,
                  small: true,
                  tooltip: 'Opens the issues page on GitHub in your browser',
                  onTap: () => launchWebUrl(AppUpdateService.issuesPage),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Logs and crash reports stay on this PC; this just opens the folder.
            VpButton(
              label: 'Open logs folder',
              icon: Icons.folder_open_outlined,
              tone: VpTone.quiet,
              small: true,
              onTap: () {
                CrashLog.logsDir.createSync(recursive: true);
                Process.run('explorer', [CrashLog.logsDir.path]);
              },
            ),
            const SizedBox(height: 16),
            Text(
              'Your complete visual novel library manager.\nTrack, organise, launch, and maintain your collection.',
              textAlign: TextAlign.center,
              style: AppText.ui(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Made with ♥ by NikoCloud\nApache License 2.0 — No telemetry. No accounts. Zero network by default.',
              textAlign: TextAlign.center,
              style: AppText.ui(
                  fontSize: 11, color: AppColors.textMuted, height: 1.8),
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      _SettingGroup(title: 'Changelog', children: [
        Container(
          height: 320,
          decoration: BoxDecoration(
            color: AppColors.bgSecondary,
            borderRadius: AppRadius.borderMd,
            border: Border.all(color: AppColors.border),
          ),
          child: const SingleChildScrollView(
            padding: EdgeInsets.all(12),
            child: ChangelogView(),
          ),
        ),
      ]),
    ]);
  }
}

/// Settings → About: check GitHub for a newer version on demand.
class _UpdateRow extends ConsumerWidget {
  const _UpdateRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(appUpdateProvider);
    final notifier = ref.read(appUpdateProvider.notifier);
    final release = st.release;

    final String? status = switch (st.phase) {
      AppUpdatePhase.upToDate => "You're on the newest version.",
      AppUpdatePhase.failed => st.error,
      _ when release != null => 'Version ${release.version} is available.',
      _ => null,
    };

    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            VpButton(
              label: 'Check for updates',
              icon: Icons.refresh,
              small: true,
              busy: st.phase == AppUpdatePhase.checking,
              onTap: st.phase == AppUpdatePhase.checking ? null : () => notifier.check(),
            ),
            if (release != null) ...[
              const SizedBox(width: 8),
              VpButton(
                label: "See what's new",
                icon: Icons.system_update_alt,
                tone: VpTone.update,
                small: true,
                onTap: () => showAppUpdateDialog(context),
              ),
            ],
          ],
        ),
        if (status != null) ...[
          const SizedBox(height: 8),
          Text(
            status,
            style: AppText.ui(
              fontSize: 12,
              color: st.phase == AppUpdatePhase.failed ? AppColors.danger : AppColors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}
