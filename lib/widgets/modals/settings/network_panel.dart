part of '../settings_modal.dart';

// ══════════════════════════════════════════════════════════════════════════════
// NETWORK PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _NetworkPanel extends ConsumerWidget {
  const _NetworkPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final locked = settings.lockdown;

    return _PanelScroll(children: [
      _SettingGroup(title: 'Access control', children: [
        // Lockdown row — highlighted
        Container(
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: locked
                ? AppColors.danger.withValues(alpha: 0.06)
                : Colors.transparent,
            borderRadius: AppRadius.borderSm,
            border: Border.all(
              color: locked
                  ? AppColors.danger.withValues(alpha: 0.2)
                  : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lockdown mode',
                      style: AppText.ui(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: locked
                            ? AppColors.danger
                            : AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Master kill-switch for all network access.',
                      style: AppText.ui(
                          fontSize: 11, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              _ToggleSwitch(
                value: locked,
                onChanged: notifier.setLockdown,
              ),
            ],
          ),
        ),
        _SettingRow(
          label: 'Update Checks',
          subtitle: 'Check for VN Pathfinder updates on startup',
          trailing: _ToggleSwitch(
            value: settings.checkUpdates,
            onChanged: notifier.setCheckUpdates,
            disabled: locked,
          ),
        ),
        _SettingRow(
          label: 'Game Update Checks',
          subtitle: "Ask F95Zone which version each game's thread is on (uses links saved by Fetch Metadata)",
          trailing: _ToggleSwitch(
            value: settings.checkGameUpdates,
            onChanged: notifier.setCheckGameUpdates,
            disabled: locked,
          ),
        ),
        _SettingRow(
          label: 'Metadata Scraping',
          subtitle: 'Fetch game info from F95Zone, LewdCorner, itch.io',
          trailing: _ToggleSwitch(
            value: settings.fetchMetadata,
            onChanged: notifier.setFetchMetadata,
            disabled: locked,
          ),
        ),
        _SettingRow(
          label: 'Site Logins',
          subtitle: 'Enable authentication to access restricted content',
          trailing: _ToggleSwitch(
            value: settings.allowProviderLogin,
            onChanged: notifier.setAllowProviderLogin,
            disabled: locked,
          ),
        ),
        _SettingRow(
          label: 'Download Page Links',
          subtitle: 'Show links to game source pages',
          trailing: _ToggleSwitch(
            value: settings.allowDownloadLinks,
            onChanged: notifier.setAllowDownloadLinks,
            disabled: locked,
          ),
        ),
        _SettingRow(
          label: 'Remote play',
          subtitle: 'Play on your phone while games run on this PC. Pair phones and get the link in the Remote play tab',
          trailing: _ToggleSwitch(
            value: settings.remotePlay,
            onChanged: notifier.setRemotePlay,
            disabled: locked,
          ),
        ),
      ]),
      if (settings.allowProviderLogin) _SettingGroup(title: 'Site logins', children: [
        const _VndbInfoCard(),
        _XenforoLoginCard(
          site: 'F95Zone',
          baseUrl: 'https://f95zone.to',
          credentials: settings.siteCredentials['f95zone'] ?? {},
          onLogin: (cookies) => notifier.setSiteCredentials('f95zone', cookies),
          onDisconnect: () => notifier.clearSiteCredentials('f95zone'),
          disabled: locked,
        ),
        _XenforoLoginCard(
          site: 'Lewd Corner',
          baseUrl: 'https://lewdcorner.com',
          credentials: settings.siteCredentials['lewdcorner'] ?? {},
          onLogin: (cookies) => notifier.setSiteCredentials('lewdcorner', cookies),
          onDisconnect: () => notifier.clearSiteCredentials('lewdcorner'),
          disabled: locked,
        ),
        _XenforoLoginCard(
          site: "Azkosel's Corner",
          baseUrl: 'https://azkoselscorner.com',
          credentials: settings.siteCredentials['azc'] ?? {},
          onLogin: (cookies) => notifier.setSiteCredentials('azc', cookies),
          onDisconnect: () => notifier.clearSiteCredentials('azc'),
          disabled: locked,
        ),
        _ItchioLoginCard(
          cookies: settings.siteCredentials['itchio'] ?? {},
          onUpdateCookies: (ck) => notifier.setSiteCredentials('itchio', ck),
          onClearCookies: () => notifier.clearSiteCredentials('itchio'),
          disabled: locked,
        ),
      ]),
    ]);
  }
}


// ── VNDB info card ─────────────────────────────────────────────────────────────
// VNDB uses a free, public JSON API — no account or login is required.

class _VndbInfoCard extends StatefulWidget {
  const _VndbInfoCard();

  @override
  State<_VndbInfoCard> createState() => _VndbInfoCardState();
}

class _VndbInfoCardState extends State<_VndbInfoCard> {
  bool _testing = false;
  bool? _ok;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _ok = null;
    });
    try {
      final results = await VndbSource.searchVndb('Steins Gate');
      if (mounted) setState(() { _testing = false; _ok = results.isNotEmpty; });
    } catch (_) {
      if (mounted) setState(() { _testing = false; _ok = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'VNDB',
                style: AppText.ui(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'Public API',
                  style: AppText.ui(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Spacer(),
              if (_ok != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: _ok!
                        ? AppColors.accent.withValues(alpha: 0.10)
                        : AppColors.danger.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    _ok! ? '✓ Reachable' : '✕ Unreachable',
                    style: AppText.ui(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _ok! ? AppColors.accent : AppColors.danger,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'VNDB (Visual Novel Database) is a free public API — '
            'no account or login required.',
            style:
                AppText.ui(fontSize: 11, color: AppColors.textMuted),
          ),
          const SizedBox(height: 8),
          _SmallButton(
            _testing ? 'Testing…' : 'Test Connection',
            onTap: _testing ? null : _test,
          ),
        ],
      ),
    );
  }
}
