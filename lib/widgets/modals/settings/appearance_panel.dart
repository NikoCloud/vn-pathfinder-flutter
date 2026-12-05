part of '../settings_modal.dart';

// ══════════════════════════════════════════════════════════════════════════════
// APPEARANCE PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _AppearancePanel extends ConsumerWidget {
  const _AppearancePanel();

  static final _accentColors = [
    (Color(0xFF4FD1A5), 'Mint'),
    (Color(0xFF6CB8FF), 'Ocean Blue'),
    (Color(0xFFBBA2FF), 'Amethyst'),
    (Color(0xFFFF7FA6), 'Rose'),
    (Color(0xFFF28B8B), 'Ruby'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return _PanelScroll(children: [
      _SettingGroup(title: 'Theme', children: [
        _SettingRow(
          label: 'Color Theme',
          subtitle: 'Choose your preferred color scheme',
          trailing: _DropdownRow(
            value: settings.theme,
            items: const ['dark', 'light', 'system'],
            labels: const ['Dark', 'Light', 'System'],
            onChanged: notifier.setTheme,
          ),
        ),
        _SettingRow(
          label: 'Accent Color',
          subtitle: 'Primary accent for highlights and buttons',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: _accentColors
                .map((c) => _ColorSwatch(
                      color: c.$1,
                      tooltip: c.$2,
                      selected:
                          settings.accentColor == _colorHex(c.$1),
                      onTap: () =>
                          notifier.setAccentColor(_colorHex(c.$1)),
                    ))
                .toList(),
          ),
        ),
        _SettingRow(
          label: 'Font Size',
          subtitle: 'Adjust the base interface font size',
          trailing: _SliderRow(
            value: settings.fontSize,
            min: 11,
            max: 16,
            divisions: 5,
            label: '${settings.fontSize.toInt()}px',
            onChanged: notifier.setFontSize,
          ),
        ),
      ]),
    ]);
  }

  // In Flutter 3.27+, Color.r/g/b return double in 0.0–1.0
  static String _colorHex(Color c) =>
      '#${(c.r * 255).round().toRadixString(16).padLeft(2, '0')}'
      '${(c.g * 255).round().toRadixString(16).padLeft(2, '0')}'
      '${(c.b * 255).round().toRadixString(16).padLeft(2, '0')}';
}

class _ColorSwatch extends StatefulWidget {
  final Color color;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  const _ColorSwatch({
    required this.color,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_ColorSwatch> createState() => _ColorSwatchState();
}

class _ColorSwatchState extends State<_ColorSwatch> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: TapTarget(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 24,
            height: 24,
            margin: const EdgeInsets.only(left: 6),
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
              border: Border.all(
                color: widget.selected
                    ? Colors.white
                    : _hovered
                        ? Colors.white.withValues(alpha: 0.5)
                        : Colors.transparent,
                width: 2,
              ),
              boxShadow: widget.selected
                  ? [
                      BoxShadow(
                          color: widget.color.withValues(alpha: 0.5),
                          blurRadius: 6)
                    ]
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _DropdownRow extends StatelessWidget {
  final String value;
  final List<String> items;
  final List<String> labels;
  final ValueChanged<String> onChanged;

  const _DropdownRow({
    required this.value,
    required this.items,
    required this.labels,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.bgInput,
        border: Border.all(color: AppColors.border),
        borderRadius: AppRadius.borderSm,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isDense: true,
          style: AppText.ui(
              fontSize: 12, color: AppColors.textPrimary),
          dropdownColor: AppColors.bgCard,
          icon: Icon(Icons.expand_more,
              size: 14, color: AppColors.textMuted),
          items: List.generate(
            items.length,
            (i) => DropdownMenuItem(
              value: items[i],
              child: Text(labels[i]),
            ),
          ),
          onChanged: (v) { if (v != null) onChanged(v); },
        ),
      ),
    );
  }
}
