part of 'project_detail_screen.dart';

// --- Hero -------------------------------------------------------------------

class _StatusHero extends StatelessWidget {
  const _StatusHero({required this.project});

  final AppProject project;

  String get _headline {
    if (project.refused) return 'You’ve reached this month’s limit';
    if (project.failed) return 'Let’s give it another go';
    return switch (project.stage) {
      BuildStage.ready => 'Your app is ready',
      BuildStage.building => 'Putting the finishing touches on it',
      BuildStage.queued => 'Your turn is coming up',
      _ => 'We’re making your app',
    };
  }

  String get _subtitle {
    if (project.refused) {
      return 'Your plan allows a few apps each month. Come back next month.';
    }
    if (project.failed) return 'Nothing is lost. You can try again below.';
    return switch (project.stage) {
      BuildStage.ready => 'Open it any time from your apps.',
      BuildStage.queued => 'This part usually takes a few minutes.',
      BuildStage.building => 'Almost there. This only takes a moment.',
      _ => 'You can leave this screen. We’ll keep going.',
    };
  }

  double get _progress {
    if (project.failed) return 0.55;
    return switch (project.stage) {
      BuildStage.generating => 0.2,
      BuildStage.pushing => 0.45,
      BuildStage.queued => 0.6,
      BuildStage.building => 0.85,
      BuildStage.ready => 1,
    };
  }

  IconData get _icon {
    if (project.failed) return Icons.heart_broken_rounded;
    if (project.stage == BuildStage.ready) return Icons.check_rounded;
    return Icons.auto_awesome_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = project.failed
        ? AppTokens.failedColor(context)
        : AppTokens.stageColor(context, project.stage);
    final label = project.refused
        ? 'Limit reached'
        : project.failed
        ? 'Needs another try'
        : project.stage.short;

    return Semantics(
      container: true,
      label: 'Your app: $label. $_headline. $_subtitle',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        padding: const EdgeInsets.all(AppTokens.gapLg + 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppTokens.radiusSheet),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _IconTile(icon: _icon, color: accent),
                const SizedBox(width: AppTokens.gapMd),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        project.parentProjectId != null
                            ? 'YOUR APP · UPDATED'
                            : 'YOUR APP',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 1.4,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _StatusPill(label: label, color: accent),
                    ],
                  ),
                ),
                const SizedBox(width: AppTokens.gapSm),
                _ProgressRing(progress: _progress, color: accent),
              ],
            ),
            const SizedBox(height: AppTokens.gapLg + 4),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              switchInCurve: Curves.easeOut,
              child: Text(
                _headline,
                key: ValueKey(_headline),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            const SizedBox(height: AppTokens.gapSm),
            Text(
              _subtitle,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Icon(icon, color: color, size: 28),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle_rounded, size: 8, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

/// The one signature element: a determinate ring that eases to the next
/// position when the app advances. One animation, no looping decoration.
class _ProgressRing extends StatelessWidget {
  const _ProgressRing({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: progress.clamp(0, 1)),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOut,
      builder: (context, value, _) => SizedBox(
        width: 64,
        height: 64,
        child: CircularProgressIndicator(
          value: value,
          strokeWidth: 7,
          color: color,
          backgroundColor: color.withValues(alpha: 0.15),
          strokeCap: StrokeCap.round,
        ),
      ),
    );
  }
}

