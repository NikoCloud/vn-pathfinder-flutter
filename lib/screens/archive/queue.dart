part of '../archive_screen.dart';

// ═══════════════════════════════════════════════════════════════════
// QUEUE SECTIONS
// ═══════════════════════════════════════════════════════════════════

class _QueueSection extends StatelessWidget {
  final String title;
  final int count;
  final bool collapsed;
  final VoidCallback onToggle;
  final Widget? trailing;
  final List<Widget> children;

  const _QueueSection({
    required this.title,
    required this.count,
    required this.collapsed,
    required this.onToggle,
    required this.children,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        children: [
          // Header
          InkWell(
            onTap: onToggle,
            hoverColor: AppColors.bgHover,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Row(
                children: [
                  Text(
                    title.toUpperCase(),
                    style: AppText.ui(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '($count)',
                    style: AppText.ui(
                        fontSize: 11, color: AppColors.textMuted),
                  ),
                  const Spacer(),
                  if (trailing != null) ...[trailing!, const SizedBox(width: 8)],
                  AnimatedRotation(
                    turns: collapsed ? -0.25 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(Icons.expand_more,
                        size: 14, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ),

          // Body
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 180),
            crossFadeState: collapsed
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            // A few rows, then it scrolls, so a long list can't push the
            // archives off the screen.
            firstChild: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 6),
                children: children,
              ),
            ),
            secondChild: const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  final String name;
  final bool isCompleted;
  final VoidCallback onCancel;

  const _QueueRow({
    required this.name,
    required this.onCancel,
    this.isCompleted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Row(
        children: [
          Icon(
            isCompleted ? Icons.check_circle_outline : Icons.hourglass_empty,
            size: 12,
            color: isCompleted ? AppColors.accent : AppColors.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              style: AppText.ui(
                fontSize: 11,
                color: isCompleted ? AppColors.textSecondary : AppColors.textMuted,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _SmallIconBtn(
            icon: Icons.close,
            onTap: onCancel,
            tooltip: isCompleted ? 'Dismiss' : 'Remove from queue',
          ),
        ],
      ),
    );
  }
}

class _QueueActionBtn extends StatefulWidget {
  final String label;
  final bool danger;
  final VoidCallback onTap;
  const _QueueActionBtn({required this.label, required this.onTap, this.danger = false});
  @override
  State<_QueueActionBtn> createState() => _QueueActionBtnState();
}

class _QueueActionBtnState extends State<_QueueActionBtn> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final color = widget.danger ? AppColors.danger : AppColors.textSecondary;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit:  (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: _hovered ? color.withValues(alpha: 0.12) : Colors.transparent,
            border: Border.all(
              color: _hovered ? color : AppColors.border,
            ),
            borderRadius: AppRadius.borderXs,
          ),
          child: Text(widget.label,
              style: AppText.ui(
                  fontSize: 11,
                  color: _hovered ? color : AppColors.textMuted)),
        ),
      ),
    );
  }
}
