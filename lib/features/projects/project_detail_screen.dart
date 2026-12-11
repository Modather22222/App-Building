import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/tokens.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/friendly_copy.dart';
import '../../core/utils/links.dart';
import '../../data/models.dart';
import '../../data/supabase_config.dart';
import 'projects_providers.dart';

/// A calm, human status screen for one app being made.
///
/// Design: Crafted Utility · Stack & Card · Material 3 Expressive. Tokens come
/// from [AppTokens] (Field palette fork). One signature move: the determinate
/// progress ring eases forward as the app moves along, paired with a gentle
/// haptic on the primary action. No CI-style timeline, no run metadata, no
/// tool names — people see the state of THEIR app and what to do next.
class ProjectDetailScreen extends ConsumerWidget {
  const ProjectDetailScreen({super.key, required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep-alive family: pushing this route right after a build starts never
    // looks up against a stale list.
    final project = ref.watch(projectByIdProvider(projectId));
    if (project == null) return const _GettingReadyScreen();

    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(project.name)),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppTokens.gutter,
                  AppTokens.gapMd,
                  AppTokens.gutter,
                  AppTokens.sectionGap,
                ),
                children: [
                  _StatusHero(project: project),
                  const SizedBox(height: AppTokens.sectionGap),
                  if (project.failed)
                    _FallbackCard(message: friendlyError(project.error))
                  else if (project.stage == BuildStage.ready)
                    _ReadyCard(project: project)
                  else
                    const _AwayCard(),
                ],
              ),
            ),
            _ActionBar(project: project, colors: colors, ref: ref),
          ],
        ),
      ),
    );
  }
}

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

// --- Supporting cards -------------------------------------------------------

class _AwayCard extends StatelessWidget {
  const _AwayCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _InfoCard(
      icon: Icons.rocket_launch_outlined,
      tint: colors.primary,
      title: 'You can step away',
      body: 'We’ll keep working on your app. Find it in Apps whenever you '
          'want to check in.',
    );
  }
}

class _FallbackCard extends StatelessWidget {
  const _FallbackCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _InfoCard(
      icon: Icons.info_outline_rounded,
      tint: colors.primary,
      title: 'What happened',
      body: message,
      selectable: true,
    );
  }
}

class _ReadyCard extends StatelessWidget {
  const _ReadyCard({required this.project});

  final AppProject project;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final rows = <(String, String)>[
      ('Added', shortDate(project.createdAt)),
      ('Your app', 'Ready to install'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.gapLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_rounded,
                    color: AppTokens.stageColor(context, BuildStage.ready)),
                const SizedBox(width: AppTokens.gapSm),
                Text('All set', style: text.titleMedium),
              ],
            ),
            const SizedBox(height: AppTokens.gapMd),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 90,
                      child: Text(
                        row.$1,
                        style: text.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        row.$2,
                        textAlign: TextAlign.end,
                        style: text.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.tint,
    required this.title,
    required this.body,
    this.selectable = false,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String body;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.gapLg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: tint, size: 22),
            const SizedBox(width: AppTokens.gapMd),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall),
                  const SizedBox(height: 6),
                  if (selectable)
                    SelectableText(
                      body,
                      style: text.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    Text(
                      body,
                      style: text.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --- Thumb-zone action bar ---------------------------------------------------

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.project,
    required this.colors,
    required this.ref,
  });

  final AppProject project;
  final ColorScheme colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final ready = project.stage == BuildStage.ready && !project.failed;
    final hasLink = project.apkUrl != null;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutter,
        AppTokens.gapMd,
        AppTokens.gutter,
        AppTokens.gapMd,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: project.refused
                  ? FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.lock_outline_rounded),
                      label: const Text('Limit reached'),
                    )
                  : project.failed
                  ? FilledButton.icon(
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        ref.read(projectsProvider.notifier).retry(project.id);
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Try again'),
                    )
                  : ready
                  ? FilledButton.icon(
                      onPressed: hasLink
                          ? () => _getApp(context, project)
                          : null,
                      icon: const Icon(Icons.download_rounded),
                      label: Text(hasLink ? 'Get your app' : 'Almost ready'),
                    )
                  : OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        context.go('/apps');
                      },
                      icon: const Icon(Icons.apps_outlined),
                      label: const Text('All your apps'),
                    ),
            ),
            if (ready)
              TextButton.icon(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  final chat = project.chatId;
                  if (chat != null && chat.isNotEmpty) {
                    context.push('/chat/$chat?source=${project.id}');
                  } else {
                    context.go('/chats');
                  }
                },
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: const Text('Change this app'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
 }
}

// --- Getting-ready state ----------------------------------------------------

class _GettingReadyScreen extends StatefulWidget {
  const _GettingReadyScreen();

  @override
  State<_GettingReadyScreen> createState() => _GettingReadyScreenState();
}

class _GettingReadyScreenState extends State<_GettingReadyScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Your app')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTokens.gutter + 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ShimmerHero(shimmer: _shimmer),
              const SizedBox(height: AppTokens.sectionGap),
              Text(
                'Getting your app ready',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: AppTokens.gapSm),
              Text(
                'It usually shows up here in a moment.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: AppTokens.gapLg),
              FilledButton.icon(
                onPressed: () => context.go('/apps'),
                icon: const Icon(Icons.apps_outlined),
                label: const Text('See all your apps'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton of the status hero: one gentle sweep, disabled when the user
/// prefers reduced motion. No spinner, no bouncing decoration.
class _ShimmerHero extends StatelessWidget {
  const _ShimmerHero({required this.shimmer});

  final Animation<double> shimmer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final base = colors.surfaceContainerHighest.withValues(alpha: 0.6);
    final highlight = colors.surfaceContainerHighest.withValues(alpha: 0.15);
    final reduce = MediaQuery.disableAnimationsOf(context);

    Widget block(double width, double height, {double radius = 10}) =>
        AnimatedBuilder(
          animation: shimmer,
          builder: (context, _) => Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: reduce
                  ? LinearGradient(colors: [base, base])
                  : LinearGradient(
                      begin: Alignment(-1 + shimmer.value * 2, 0),
                      end: Alignment(-0.4 + shimmer.value * 2, 0),
                      colors: [base, highlight, base],
                    ),
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(AppTokens.gapLg + 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusSheet),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              block(56, 56, radius: 18),
              const SizedBox(width: AppTokens.gapMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    block(72, 10),
                    const SizedBox(height: 10),
                    block(112, 22, radius: AppTokens.radiusPill),
                  ],
                ),
              ),
              const SizedBox(width: AppTokens.gapSm),
              block(56, 56, radius: 28),
            ],
          ),
          const SizedBox(height: AppTokens.gapLg + 4),
          block(190, 24),
          const SizedBox(height: AppTokens.gapSm),
          block(260, 14),
        ],
      ),
    );
  }
}

// --- Install action ---------------------------------------------------------

Future<void> _getApp(BuildContext context, AppProject project) async {
  HapticFeedback.mediumImpact();
  final messenger = ScaffoldMessenger.of(context);
  final link = project.apkUrl;
  if (link == null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Your app is almost ready. Try again in a moment.'),
      ),
    );
    return;
  }
  // The link comes from a server row and is handed to the OS: only trusted
  // hosts are allowed, even though the user never sees the address.
  if (!isTrustedDownloadUrl(link)) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('This link is no longer valid. Try again in a moment.'),
      ),
    );
    return;
  }
  try {
    final launched = await launchUrl(
      Uri.parse(link),
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open your app. Try again.')),
      );
      return;
    }
    if (SupabaseConfig.enabled) {
      try {
        await SupabaseConfig.client
            .from('funnel_events')
            .insert({'kind': 'download', 'project_id': project.id});
      } catch (_) {
        // Silent degrade: telemetry never disturbs the action.
      }
    }
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not open your app. Try again.')),
    );
  }
}
