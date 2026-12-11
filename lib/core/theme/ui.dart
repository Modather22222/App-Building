import 'package:flutter/material.dart';

import 'tokens.dart';

/// Shared, expressive Mobile 3 primitives for every screen. Tokens come from
/// [AppTokens] so light/dark and contrast stay consistent app-wide.

/// Tinted squircle icon tile (soft brand surface, no glass on content cards).
class AppIconTile extends StatelessWidget {
  const AppIconTile({
    super.key,
    required this.icon,
    this.color,
    this.size = 56,
    this.iconSize = 26,
  });

  final IconData icon;
  final Color? color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = color ?? colors.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size * 0.34),
      ),
      child: Icon(icon, color: tint, size: iconSize),
    );
  }
}

/// Overline label used above sections and hero blocks.
class AppOverline extends StatelessWidget {
  const AppOverline(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
            letterSpacing: 1.4,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
    );
  }
}

/// Full-width, thumb-zone primary action used on empty states and heroes.
class AppPrimaryAction extends StatelessWidget {
  const AppPrimaryAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.tonal = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: tonal
          ? FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: Icon(icon, size: 20),
              label: Text(label),
            )
          : FilledButton.icon(
              onPressed: onPressed,
              icon: Icon(icon, size: 20),
              label: Text(label),
            ),
    );
  }
}

/// Designed zero state: icon → headline → one sentence → one clear next step,
/// with an optional ghost preview of the populated UI.
class AppStateView extends StatelessWidget {
  const AppStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onAction,
    this.ghost,
  });

  final IconData icon;
  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onAction;
  final Widget? ghost;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppTokens.gutter + 8,
          AppTokens.sectionGap,
          AppTokens.gutter + 8,
          AppTokens.sectionGap,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ghost != null) ...[
              ghost!,
              const SizedBox(height: AppTokens.sectionGap),
            ],
            Center(child: AppIconTile(icon: icon, size: 80, iconSize: 36)),
            const SizedBox(height: AppTokens.gapLg + 4),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: AppTokens.gapSm),
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppTokens.sectionGap),
            AppPrimaryAction(
              label: actionLabel,
              icon: Icons.add_rounded,
              onPressed: onAction,
            ),
          ],
        ),
      ),
    );
  }
}
